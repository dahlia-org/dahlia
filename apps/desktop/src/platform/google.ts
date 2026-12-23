import type { GoogleAccess, GoogleStatus } from "../contract/library";

const scopes = {
  calendar:["https://www.googleapis.com/auth/calendar.calendarlist.readonly","https://www.googleapis.com/auth/calendar.events.readonly"],
  drive:["https://www.googleapis.com/auth/drive.file"],
};
export function googleLocation(profile?: string) {
  return {service:"Dahlia Bun Google", name:profile ? `dev-${profile}` : "account"};
}
export function googleKeychain(profile?: string) {
  const location=googleLocation(profile);
  return {
    revokeOnDisconnect: profile === undefined,
    get:()=>Bun.secrets.get(location),
    set:(value:string)=>Bun.secrets.set({...location,value}),
    remove:()=>Bun.secrets.delete(location),
  };
}
type Account={subject:string;email:string;refresh:string;calendar:boolean;drive:boolean};
type Grant={access_token:string;expires_in:number;refresh_token?:string;scope?:string};
type Transport=(url:URL,init:RequestInit)=>Promise<Response>;
const connectionError=()=>new Error("Google への接続を確認し、必要に応じて再接続してください。");

async function authorize(client:string,access:string[],hint:string|undefined,open:(url:string)=>boolean,signal:AbortSignal) {
  const state=crypto.randomUUID();
  const verifier=Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
  const challenge=new Bun.CryptoHasher("sha256").update(verifier).digest("base64url");
  const callback=Promise.withResolvers<string>();
  const server=Bun.serve({hostname:"127.0.0.1",port:0,maxRequestBodySize:1024,fetch(request){
    const url=new URL(request.url);
    if (request.method!=="GET" || url.href.split("?")[0]!==redirect || url.searchParams.get("state")!==state) return new Response(null,{status:400});
    callback.resolve(url.searchParams.get("code") ?? "");
    return new Response("Return to Dahlia Bun. You may close this window.",{headers:{"Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
  }});
  const redirect=`http://127.0.0.1:${server.port}/oauth2redirect`;
  const abort=()=>callback.resolve("");
  signal.addEventListener("abort",abort,{once:true});
  try {
    signal.throwIfAborted();
    const params=new URLSearchParams({client_id:client,redirect_uri:redirect,response_type:"code",scope:access.join(" "),
      access_type:"offline",prompt:hint?"consent":"select_account consent",state,code_challenge:challenge,code_challenge_method:"S256"});
    if (hint) params.set("login_hint",hint);
    if (!open(`https://accounts.google.com/o/oauth2/v2/auth?${params}`)) throw new Error("ブラウザを開けませんでした。");
    const code=await callback.promise;
    if (!code) throw new Error("Google の接続を中止しました。");
    return {code,redirect_uri:redirect,code_verifier:verifier,grant_type:"authorization_code"};
  } finally {
    signal.removeEventListener("abort",abort);
    void server.stop();
  }
}

export class GoogleAccount {
  private login?:AbortController;
  private session=new AbortController();
  private token?:{value:string;expires:number};
  private refresh?:Promise<Grant>;
  private changing=false;

  constructor(private client=process.env.GOOGLE_CLIENT_ID,private secret=process.env.GOOGLE_CLIENT_SECRET,
    private vault=googleKeychain(),private http:Transport=fetch) {}

  private async account():Promise<Account|undefined> {
    if (!this.client || !this.secret) return;
    const value=await this.vault.get();
    if (value) return JSON.parse(value);
  }

  async status():Promise<GoogleStatus> {
    const current=await this.account();
    return {configured:!!this.client && !!this.secret,email:current?.email,calendar:!!current?.calendar,drive:!!current?.drive};
  }

  private async send(url:URL,options:RequestInit,signal:AbortSignal) {
    const response=await this.http(url,{...options,redirect:"error",signal:AbortSignal.any([signal,AbortSignal.timeout(45_000)])}).catch(()=>{throw connectionError();});
    signal.throwIfAborted();
    if (!response.ok) throw connectionError();
    return response;
  }

  private async grant(fields:Record<string,string>,signal:AbortSignal) {
    if (!this.client || !this.secret) throw connectionError();
    const body=new URLSearchParams({...fields,client_id:this.client,client_secret:this.secret});
    const response=await this.send(new URL("https://oauth2.googleapis.com/token"),{method:"POST",body},signal);
    const result=await response.json() as Grant;
    if (!result.access_token || !(result.expires_in>0)) throw connectionError();
    return result;
  }

  private reset(grant?:Grant) {
    this.session.abort(); this.session=new AbortController();
    this.refresh=undefined;
    this.token=grant && {value:grant.access_token,expires:Date.now()+grant.expires_in*1000};
  }

  async connect(access:GoogleAccess,open:(url:string)=>boolean,onNewCalendar?:()=>void) {
    if (!this.client || !this.secret || !Object.hasOwn(scopes,access)) throw connectionError();
    if (this.changing) throw new Error("Google の接続を変更中です。");
    this.changing=true;
    this.login=new AbortController();
    const signal=AbortSignal.any([this.login.signal,AbortSignal.timeout(200_000)]);
    try {
      const old=await this.account();
      const requested=["openid","email","profile",...(old?.calendar || access==="calendar" ? scopes.calendar : []),
        ...(old?.drive || access==="drive" ? scopes.drive : [])];
      const grant=await this.grant(await authorize(this.client,requested,old?.email,open,signal),signal);
      const permissions=grant.scope===undefined ? requested : grant.scope.split(" ");
      if (!requested.slice(3).every(scope=>permissions.includes(scope)) || !grant.refresh_token) throw connectionError();
      const response=await this.send(new URL("https://openidconnect.googleapis.com/v1/userinfo"),
        {headers:{Authorization:`Bearer ${grant.access_token}`}},signal);
      const {sub,email}=await response.json() as {sub:string;email:string};
      if (!sub || !email || old && old.subject!==sub) throw new Error("同じ Google アカウントを選択してください。");
      const account:Account={subject:sub,email,refresh:grant.refresh_token,calendar:requested.includes(scopes.calendar[0]),drive:requested.includes(scopes.drive[0])};
      signal.throwIfAborted();
      await this.vault.set(JSON.stringify(account));
      this.reset(grant);
      if (!old?.calendar && account.calendar) onNewCalendar?.();
      return {configured:true,email,calendar:account.calendar,drive:account.drive};
    } finally { this.login=undefined; this.changing=false; }
  }

  cancel() { this.login?.abort(); }
  shutdown() { this.cancel(); this.session.abort(); }

  async disconnect(removed:()=>void) {
    if (this.changing) throw new Error("Google の接続を変更中です。");
    this.changing=true;
    try {
      const current=await this.account();
      await this.vault.remove();
      this.reset();
      removed();
      if (current && this.vault.revokeOnDisconnect) await this.send(new URL("https://oauth2.googleapis.com/revoke"),
        {method:"POST",body:new URLSearchParams({token:current.refresh})},this.session.signal).catch(()=>{
          throw new Error("Mac の接続情報は削除しました。Google アカウント側でアクセス権を取り消してください。");
        });
    } finally { this.changing=false; }
  }

  async access(kind:GoogleAccess) {
    const session=this.session.signal;
    const account=await this.account();
    session.throwIfAborted();
    if (!account?.[kind]) throw connectionError();
    const namespace=new Bun.CryptoHasher("sha256").update(account.subject).digest("hex");
    const request=async(path:string,init:RequestInit={})=>{
      const url=new URL(path,"https://www.googleapis.com");
      if (url.origin!=="https://www.googleapis.com" || !(kind==="calendar" ? url.pathname.startsWith("/calendar/v3/") :
        /^\/(upload\/)?drive\/v3\/files(\/|$)/.test(url.pathname))) throw connectionError();
      const signal=init.signal ? AbortSignal.any([session,init.signal]) : session;
      signal.throwIfAborted();
      if (!this.token || this.token.expires<Date.now()+60_000) {
        this.refresh??=this.grant({grant_type:"refresh_token",refresh_token:account.refresh},session)
          .finally(()=>{if (!session.aborted) this.refresh=undefined;});
        const grant=await this.refresh;
        signal.throwIfAborted();
        this.token={value:grant.access_token,expires:Date.now()+grant.expires_in*1000};
      }
      const headers=new Headers(init.headers);
      headers.set("Authorization",`Bearer ${this.token.value}`);
      return this.send(url,{...init,headers},signal);
    };
    return {namespace,request};
  }
}

export type GoogleClient=Awaited<ReturnType<GoogleAccount["access"]>>;
