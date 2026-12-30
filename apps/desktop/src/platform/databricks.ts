import { join } from "node:path";
import { gatewayHost, serviceName } from "../contract/gateway";
import { ModelUnavailable } from "../contract/provider";
import { piSecrets } from "./pi-secrets";
import { supportsPiModel } from "./pi-resources";

type Tokens={access:string;refresh:string;expires:number;clientId?:string};

export function toolCredentials(root:string) {
  return piSecrets(join(root,"unity-tools"));
}

export class Databricks {
  constructor(private root:string,private lock:<T>(root:string,host:string,run:()=>Promise<T>)=>Promise<T>,
    private keys=piSecrets(join(root,"unity")),
    private request:(url:string,init:RequestInit)=>Promise<Response>=fetch,private clientFile?:string) {}

  private async clientId() {
    const id=this.clientFile ? await Bun.file(this.clientFile).json() : "databricks-cli";
    if (typeof id!=="string" || !id) throw new Error("このアプリには Databricks の OAuth クライアント ID が設定されていません。");
    return id;
  }

  private async exchange(host:string,client_id:string,fields:Record<string,string>,signal:AbortSignal,beforeIdentityChange?:()=>void|Promise<void>) {
    const response=await this.request(`https://${host}/oidc/v1/token`,{
      method:"POST",body:new URLSearchParams({client_id,...fields}),redirect:"error",signal,
    });
    signal.throwIfAborted();
    if (fields.grant_type==="refresh_token" && [400,401,403].includes(response.status))
      throw new ModelUnavailable("Databricks に再ログインしてください。");
    if (!response.ok) throw new Error(`Databricks OAuth (HTTP ${response.status})`);
    const data=await response.json() as Record<string,unknown>;
    const refresh=data.refresh_token ?? fields.refresh_token;
    if (typeof data.access_token!=="string" || !data.access_token || typeof refresh!=="string" || !refresh ||
      typeof data.expires_in!=="number" || !(data.expires_in>0)) throw new Error("Invalid Databricks token response");
    signal.throwIfAborted();
    // Once the old gateway is reset, finish committing the replacement even if the browser is cancelled.
    await beforeIdentityChange?.();
    await this.keys.set(host,JSON.stringify({access:data.access_token,refresh,expires:Date.now()+data.expires_in*1000,clientId:client_id}));
    return data.access_token;
  }

  async token(address:string,rejected?:string) {
    const host=gatewayHost(address);
    return this.lock(this.root,host,async()=>{
      const value=await this.keys.get(host);
      if (!value) throw new ModelUnavailable("Sign in to Databricks in Dahlia.");
      const current:Tokens=JSON.parse(value);
      const client=await this.clientId();
      if ((current.clientId ?? "databricks-cli")!==client) throw new ModelUnavailable("Databricks に再ログインしてください。");
      if (current.expires>Date.now()+300000 && current.access!==rejected) return current.access;
      return this.exchange(host,client,{grant_type:"refresh_token",refresh_token:current.refresh},AbortSignal.timeout(12000));
    });
  }

  logout(address:string) {
    const host=gatewayHost(address);
    return this.lock(this.root,host,()=>this.keys.remove(host));
  }

  async login(address:string,open:(url:string)=>boolean,signal:AbortSignal,service?:string,beforeIdentityChange?:()=>void|Promise<void>) {
    const host=gatewayHost(address),origin=`https://${host}`;
    const client_id=await this.clientId();
    const resource=service ? `${origin}/ai-gateway/mcp-services/${serviceName(service)}` : undefined;
    const state=crypto.randomUUID(),verifier=crypto.randomUUID()+crypto.randomUUID();
    const callback=Promise.withResolvers<string>();
    const abort=()=>callback.reject(signal.reason);
    signal.throwIfAborted();
    const lastPort=client_id==="databricks-cli" ? 8040 : 8024;
    for (let port=8020;port<=lastPort;port++) {
      const redirect_uri=`http://localhost:${port}`;
      let server;
      try {
        server=Bun.serve({hostname:"127.0.0.1",port,fetch(req){
          const url=new URL(req.url);
          if (req.method!=="GET" || url.pathname!=="/" || url.searchParams.get("state")!==state) return new Response(null,{status:400});
          const code=url.searchParams.get("code");
          if (code) callback.resolve(code);
          else callback.reject(new Error("Databricks sign-in cancelled."));
          return new Response("Return to Dahlia.",{headers:{Connection:"close","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
        }});
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code==="EADDRINUSE") continue;
        throw error;
      }
      signal.addEventListener("abort",abort,{once:true});
      try {
        const params=new URLSearchParams({client_id,redirect_uri,state,response_type:"code",
          scope:"ai-gateway unity-catalog offline_access",code_challenge_method:"S256",
          code_challenge:Bun.CryptoHasher.hash("sha256",verifier).toString("base64url"),...(resource && {resource})});
        // Service consent happens in the browser and can succeed even if the callback is lost.
        if (resource) await beforeIdentityChange?.();
        if (!open(`${origin}/oidc/v1/authorize?${params}`)) throw new Error("Cannot open browser.");
        const code=await callback.promise;
        if (!resource) await this.lock(this.root,host,()=>this.exchange(host,client_id,{grant_type:"authorization_code",code,redirect_uri,code_verifier:verifier},signal,beforeIdentityChange));
        return;
      } finally {
        signal.removeEventListener("abort",abort);
        void server.stop();
      }
    }
    throw new Error(`Databricks callback ports 8020–${lastPort} are busy.`);
  }

  async authorized(address:string,url:URL,init:RequestInit,validate?:()=>void) {
    const host=gatewayHost(address);
    if (url.origin!==`https://${host}` || url.username || url.password) throw new Error("Invalid Gateway destination");
    const send=(access:string)=>{
      validate?.();
      const headers=new Headers(init.headers);
      headers.set("authorization",`Bearer ${access}`);
      return this.request(url.href,{...init,headers,redirect:"error"});
    };
    const token=await this.token(host);
    const response=await send(token);
    if (response.status!==401) return response;
    await response.body?.cancel();
    return send(await this.token(host,token));
  }

  async services(host:string,kind:"model"|"mcp"="mcp",cancel?:AbortSignal) {
    const url=new URL(`https://${gatewayHost(host)}/api/2.1/unity-catalog/${kind}-services`);
    url.searchParams.set("parent","schemas/system.ai");
    if (kind==="mcp") url.searchParams.set("view","BASIC");
    const names=new Map<string,boolean|undefined>(),timeout=AbortSignal.timeout(30000);
    const signal=cancel ? AbortSignal.any([timeout,cancel]) : timeout;
    for (let page=0;page<100;page++) {
      const response=await this.authorized(host,url,{signal});
      if (!response.ok) throw new Error(`Unity Catalog (HTTP ${response.status})`);
      const data=await response.json() as {mcp_services?:{name:string;config?:{connection?:{status?:string}}}[];
        model_services?:{name:string;supported_api_types?:string[];capabilities?:{function_calling?:boolean;image_input?:boolean}}[];next_page_token?:string};
      if (kind==="model") for (const item of data.model_services ?? []) {
        const name=item.name?.replace(/^model-services\//,"");
        if (name?.startsWith("system.ai.") && item.capabilities?.function_calling!==false &&
            supportsPiModel(name,item.supported_api_types)) {
          const vision=item.capabilities?.image_input;
          names.set(serviceName(name),typeof vision==="boolean" ? vision : undefined);
        }
      }
      else for (const item of data.mcp_services ?? []) {
        const status=item.config?.connection?.status;
        if (!status || status==="ACTIVE") names.set(serviceName(item.name.replace(/^mcp-services\//,"")),undefined);
      }
      if (!data.next_page_token) return names;
      url.searchParams.set("page_token",data.next_page_token);
    }
    throw new Error("Too many Unity Catalog pages.");
  }
}
