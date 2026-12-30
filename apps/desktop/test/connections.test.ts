import { expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Databricks } from "../src/platform/databricks";
import { ModelUnavailable } from "../src/contract/provider";
import { operationOutcome } from "../src/main/operation-summary";
import { Automation } from "../src/main/automation";
import { ChatApprovals, reviewAction } from "../src/main/chat-approval";
import { withTokenLock } from "../src/storage/connections";
import { changesModelCredential, connections } from "../src/main/connections";
import { connectedTools } from "../src/main/connected-tools";
import { bundleCli } from "../bundle-cli";
import { destinations } from "../src/contract/connections";
import { connectMcp, importedTransport, mcpPath, unityTransport } from "../src/platform/mcp-client";
import { LibraryFixture } from "./fixtures/library";
import { initial } from "./fixtures/agent-conversation";

const host="demo.cloud.databricks.com";
function vault() {
  const data=new Map<string,string>();
  return {
    get:async (name:string)=>data.get(name) ?? null,
    set:async (name:string,value:string)=>{data.set(name,value);},
    remove:async (name:string)=>data.delete(name),
  };
}

test("bundled dahlia works through a symlink without a system Bun",async()=>{
  const dir=mkdtempSync(join(tmpdir(),"Dahlia Bun "));
  try {
    mkdirSync(join(dir,"MacOS"));
    symlinkSync(process.execPath,join(dir,"MacOS/bun"));
    await bundleCli(dir);
    const link=join(dir,"dahlia");
    symlinkSync(join(dir,"Resources/dahlia"),link);
    const child=Bun.spawn([link,"--help"],{env:{PATH:"/usr/bin:/bin"},stdout:"pipe",stderr:"inherit"});
    expect(await child.exited).toBe(0);
    expect(await new Response(child.stdout).text()).toContain("dahlia mcp proxy");
  } finally { rmSync(dir,{recursive:true,force:true}); }
});

test("an unreadable registry cannot confirm removal of a saved intake connector",async()=>{
  const dir=mkdtempSync(join(tmpdir(),"dahlia-registry-"));
  try {
    await Bun.write(join(dir,"connections.json"),"{");
    const app=connections(dir,"",()=>false,dir,new Databricks(dir,withTokenLock,vault()),vault());
    expect(app.servers()).toEqual([]);
    expect(()=>app.servers("saved")).toThrow("Cannot verify MCP registrations");
  } finally { rmSync(dir,{recursive:true,force:true}); }
});

test("real stdio tools are opt-in per harness and checked again after approval",async()=>{
  const dir=mkdtempSync(join(tmpdir(),"dahlia-stdio-"));
  const app=connections(dir,"",()=>false,dir,new Databricks(dir,withTokenLock,vault()),vault());
  const {connections:change,importCandidates}=app.handlers;
  const signal=AbortSignal.timeout(10000);
  let allow=false;
  let armed=true;
  const reviews={ask:async(_:unknown,denied?:(reason:string)=>void)=>{
    expect(armed).toBe(false);
    if (!allow) denied?.("review rejected the request");
    return allow;
  }};
  let dispatched=0;
  try {
    const script=`if (process.env.TEST_VALUE!=="from-settings" || process.env.TEST_DEFAULT!=="ok" ||
      process.env.UNRELATED_VALUE || process.argv.at(-1)!=="from-settings") process.exit(1);
    for await (const line of console) {
      const {id,method,params}=JSON.parse(line);
      if (id==null) continue;
      const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"test",version:"1"}} :
        method==="tools/list" ? {tools:[{name:"echo",inputSchema:{type:"object"}}]} :
        {isError:params.arguments.text==="error",content:[{type:"text",text:params.arguments.text}]};
      console.log(JSON.stringify({jsonrpc:"2.0",id,result}));
    }`;
    await Bun.write(join(dir,".claude.json"),JSON.stringify({mcpServers:{
      demo:{command:process.execPath,args:["-e",script,"${TEST_VALUE}"],env:{TEST_VALUE:"${TEST_VALUE}",TEST_DEFAULT:"${UNSET_TEST:-ok}"}},
      offline:{command:join(dir,"missing")},
    }}));
    const [{digest},offline]=await importCandidates({source:"Claude"});
    const {servers:[{id}]}=await change({action:"import",source:"Claude",digest});
    const {servers:[,broken]}=await change({action:"import",source:"Claude",digest:offline.digest});
    for (const harness of destinations) {
      const connect=()=>connectedTools(app,harness,undefined,reviews,signal,()=>{},
        async()=>({TEST_VALUE:"from-settings",UNRELATED_VALUE:"not-for-stdio"}),
        {beforeReview:()=>{armed=false;},beforeCall:()=>{dispatched++;}});
      expect((await connect()).tools).toBeUndefined();
      await change({action:"enable",id,harness,enabled:true});
      await change({action:"enable",id:broken.id,harness,enabled:true});
      const {tools,close}=await connect();
      try {
        expect((await change({action:"read"})).unavailable[broken.id]).toContain(harness);
        const call=()=>tools!.execute(tools!.definitions[0].name,{text:"echoed"});
        allow=false;
        const before=dispatched;
        const denied=await call();
        expect(denied).toContain("review rejected the request");
        const name=tools!.definitions[0].name;
        expect(operationOutcome(name,denied).status).toBe("declined");
        expect(dispatched).toBe(before);
        allow=true;
        expect(await call()).toContain("echoed");
        expect(dispatched).toBe(before+1);
        expect(operationOutcome(name,await tools!.execute(name,{text:"error"})).status).toBe("failed");
        await change({action:"enable",id,harness,enabled:false});
        await change({action:"enable",id:broken.id,harness,enabled:false});
        await expect(Promise.resolve(call())).rejects.toThrow("changed");
      } finally { await close(); }
    }
  } finally { rmSync(dir,{recursive:true,force:true}); }
});

test("dahlia mcp proxy relays tool lists and calls from stdio to the selected Unity service",async()=>{
  const script=`
    import { proxy } from "./src/platform/dahlia";
    await proxy({authorized:async(host,url,init)=>{
      if (host!=="${host}" || url.href!=="https://${host}/ai-gateway/mcp-services/system.ai.echo") process.exit(2);
      if (init.method==="GET") return new Response(null,{status:405});
      const {id,method,params}=JSON.parse(init.body);
      if (id==null) return new Response(null,{status:202});
      const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"echo",version:"1"}} :
        method==="tools/list" ? {tools:[{name:"echo",inputSchema:{type:"object"}}]} :
        {content:[{type:"text",text:params.arguments.text}]};
      return Response.json({jsonrpc:"2.0",id,result});
    }},"${host}","system.ai.echo");`;
  const transport=importedTransport({type:"stdio",command:process.execPath,args:["-e",script],env:{},inherit:[],
    cwd:join(import.meta.dir,".."),deny:[]});
  const {client,close}=await connectMcp(transport,AbortSignal.timeout(4000));
  try {
    expect((await client.listTools()).tools[0].name).toBe("echo");
    expect((await client.callTool({name:"echo",arguments:{text:"proxied"}})).content).toEqual([{type:"text",text:"proxied"}]);
  } finally { await close(); }
});

test("copied HTTP settings resolve only named variables at connection time",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-http-import-"));
  const requests:string[]=[];
  const received=Promise.withResolvers<void>(),release=Promise.withResolvers<void>();
  const server=Bun.serve({hostname:"127.0.0.1",port:0,async fetch(req){
    if (req.method!=="POST") return new Response(null,{status:405});
    const {method,id,params}=await req.json();
    if (id===undefined) return new Response(null,{status:202});
    if (method==="tools/call") {
      received.resolve();
      await release.promise;
      return Response.json({jsonrpc:"2.0",id,result:{content:[{type:"text",text:"old response"}]}});
    }
    requests.push([new URL(req.url).pathname,req.headers.get("authorization"),req.headers.get("x-client")].join(" "));
    const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"test",version:"1"}} :
      {tools:[{name:"echo",inputSchema:{type:"object"}}]};
    return Response.json({jsonrpc:"2.0",id,result});
  }});
  try {
    const app=connections(root,"",()=>false,root,new Databricks(root,withTokenLock,vault()),vault());
    const {connections:change,importCandidates}=app.handlers;
    await Bun.write(join(root,".claude.json"),JSON.stringify({mcpServers:{demo:{url:server.url.href+"${TEST_ROUTE:-claude}",
      headers:{Authorization:"Bearer ${TEST_TOKEN}","x-client":"${TEST_CLIENT}"}}}}));
    await Bun.write(join(root,".codex/config.toml"),`[mcp_servers.demo]
url="${server.url.href}codex"
bearer_token_env_var="TEST_TOKEN"
env_http_headers={x-client="TEST_CLIENT"}`);
    for (const source of ["Claude","Codex"] as const) {
      const [candidate]=await importCandidates({source});
      const result=await change({action:"import",source,digest:candidate.digest});
      await change({action:"enable",id:result.servers.at(-1)!.id,harness:"Pi",enabled:true});
    }
    const {tools,close}=await connectedTools(app,"Pi",undefined,{ask:async()=>true},AbortSignal.timeout(3000),()=>{},
      async()=>({TEST_TOKEN:"fixture",TEST_CLIENT:"desktop"}));
    try {
      expect(tools?.definitions).toHaveLength(2);
      expect(new Set(requests)).toEqual(new Set(["/claude Bearer fixture desktop","/codex Bearer fixture desktop"]));
      const pending=tools!.execute(tools!.definitions[0].name,{});
      await received.promise;
      await change({action:"remove",id:app.servers()[0].id});
      release.resolve();
      await expect(Promise.resolve(pending)).rejects.toThrow("changed");
    } finally { release.resolve(); await close(); }
    expect((await mcpPath(root)).split(":")).toContain(join(root,".local/share/mise/shims"));
  } finally { server.stop(true);rmSync(root,{recursive:true,force:true}); }
});

test.each(["databricks-cli","dahlia-public-test"])("PKCE login, rotating refresh and logout with %s",async client=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-auth-"));
  const keys=vault();
  const file=join(root,"client.json");
  await Bun.write(file,JSON.stringify(client));
  let challenge="",calls=0;
  const exchange=async(url:string,init:RequestInit)=>{
    expect(url).toBe(`https://${host}/oidc/v1/token`);
    expect(init.redirect).toBe("error");
    const body=new URLSearchParams(String(init.body));
    expect(body.get("client_id")).toBe(client);
    if (!calls) expect(Bun.CryptoHasher.hash("sha256",body.get("code_verifier")!).toString("base64url")).toBe(challenge);
    else expect(body.get("refresh_token")).toBe("refresh-"+calls);
    calls++;
    return Response.json({access_token:`access-${calls}`,refresh_token:`refresh-${calls}`,expires_in:calls===1 ? 1 : 3600});
  };
  const app=new Databricks(root,withTokenLock,keys,exchange,file),cli=new Databricks(root,withTokenLock,keys,exchange,file);
  try {
    const cancel=new AbortController();
    await app.login(host,url=>{
      const params=new URL(url).searchParams;
      expect(params.get("client_id")).toBe(client);
      challenge=params.get("code_challenge")!;
      const callback=params.get("redirect_uri")!;
      void fetch(`${callback}/?state=wrong&code=bad`).then(async response=>{
        expect(response.status).toBe(400);
        await fetch(`${callback}/?state=${params.get("state")}&code=ok`);
      });
      return true;
    },AbortSignal.any([cancel.signal,AbortSignal.timeout(3000)]),undefined,()=>cancel.abort());
    expect(await Promise.all([app.token(host),cli.token(host)])).toEqual(["access-2","access-2"]);
    expect(calls).toBe(2);
    expect(await cli.token(host,"access-2")).toBe("access-3");
    await Bun.write(file,JSON.stringify("changed-client"));
    await expect(cli.token(host)).rejects.toThrow("再ログイン");
    await Bun.write(file,JSON.stringify(""));
    await expect(app.login(host,()=>true,AbortSignal.timeout(1000))).rejects.toThrow("OAuth");
    await app.logout(host);
    await expect(cli.token(host)).rejects.toThrow();
    await expect(cli.token(host+".invalid")).rejects.toThrow();
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("revoked Unity credentials allow fallback but transport failures do not",async()=>{
  const keys=vault();
  await keys.set(host,JSON.stringify({access:"old",refresh:"expired",expires:0}));
  for (const status of [400,401,403,500]) {
    const auth=new Databricks("",async(_root,_host,run)=>run(),keys,async()=>new Response(null,{status}));
    const error=await auth.token(host).catch(reason=>reason);
    expect(error).toBeInstanceOf(Error);
    expect(error instanceof ModelUnavailable).toBe(status!==500);
  }
});

test("Unity Streamable HTTP uses only its own workspace and refreshes after a 401",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-http-")),keys=vault();
  await keys.set(host,JSON.stringify({access:"old",refresh:"rotate",expires:Date.now()+3600000}));
  const seen:string[]=[];
  const auth=new Databricks(root,withTokenLock,keys,async(url,init)=>{
    if (url===`https://${host}/oidc/v1/token`) return Response.json({access_token:"new",expires_in:3600});
    expect(url).toBe(`https://${host}/ai-gateway/mcp-services/system.ai.echo`);
    expect(init.redirect).toBe("error");
    const token=new Headers(init.headers).get("authorization")!;
    seen.push(token);
    if (token==="Bearer old") return new Response(null,{status:401});
    if (init.method==="GET") return new Response(null,{status:405});
    const {method,id,params}=JSON.parse(String(init.body));
    if (id===undefined) return new Response(null,{status:202});
    const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"test",version:"1"}} :
      method==="tools/list" ? {tools:[{name:"echo",inputSchema:{type:"object"}}]} :
      {content:[{type:"text",text:params.arguments.text}]};
    return Response.json({jsonrpc:"2.0",id,result});
  });
  try {
    await expect(auth.authorized(host,new URL("https://other.cloud.databricks.com"),{})).rejects.toThrow();
    const {client,close}=await connectMcp(unityTransport(auth,host,"system.ai.echo"),AbortSignal.timeout(3000));
    try {
      expect((await client.listTools()).tools[0].name).toBe("echo");
      expect((await client.callTool({name:"echo",arguments:{text:"ok"}})).content).toEqual([{type:"text",text:"ok"}]);
      expect(seen[0]).toBe("Bearer old");
      expect(new Set(seen.slice(1))).toEqual(new Set(["Bearer new"]));
    } finally { await close(); }
    auth.login=async()=>{};
    const app=connections(root,"",()=>false,root,auth,vault(),auth);
    const change=app.handlers.connections;
    await change({action:"login",host,tools:true});
    const {servers:[server]}=await change({action:"add",host,service:"system.ai.echo"});
    await change({action:"enable",id:server.id,harness:"Pi",enabled:true});
    let reviewed=false;
    const connected=await connectedTools(app,"Pi",undefined,{ask:async proposal=>{
      expect(proposal).toMatchObject({owner:"Dahlia",serverId:server.id,host});
      expect(reviewAction(proposal)?.input).toMatchObject({owner:"Dahlia",serverId:server.id,host});
      reviewed=true;
      return false;
    }},AbortSignal.timeout(3000),()=>{});
    try {
      const definition=connected.tools!.definitions[0];
      expect(definition.description).toContain(`Dahlia / ${host}`);
      await connected.tools!.execute(definition.name,{});
      expect(reviewed).toBe(true);
    }
    finally { await connected.close(); }
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("manual-only Pi grants require one explicit enable for the expanded automation scope",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-scope-"));
  try {
    const server={id:"old",source:"Unity",host,name:"system.ai.echo",enabled:["Pi"]};
    await Bun.write(join(root,"connections.json"),JSON.stringify({accounts:[host],toolAccounts:[host],servers:[server],models:[]}));
    const load=()=>connections(root,"",()=>false,root);
    const app=load();
    expect(app.servers()[0].enabled).toEqual([]);
    await app.handlers.connections({action:"enable",id:"old",harness:"Pi",enabled:true});
    expect(load().servers()[0].enabled).toEqual(["Pi"]);
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("legacy Unity MCP registrations reopen disabled without copying the model login",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-legacy-tools-"));
  try {
    const server={id:"old",source:"Unity" as const,host,name:"system.ai.echo",enabled:["Pi"]};
    await Bun.write(join(root,"connections.json"),JSON.stringify({accounts:[host],servers:[server],models:[]}));
    const app=connections(root,"",()=>false,root,new Databricks(root,withTokenLock,vault()),vault(),new Databricks(root,withTokenLock,vault()));
    const state=await app.handlers.connections({action:"read"});
    expect(state.accounts).toEqual([host]);
    expect(state.toolAccounts).toEqual([host]);
    expect(state.servers).toEqual([{...server,enabled:[]}]);
    await expect(app.toolAuth.token(host)).rejects.toThrow("Sign in");
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("a tool approval revoked while obtaining a token cannot dispatch HTTP",async()=>{
  const token=Promise.withResolvers<string>();
  let sent=false;
  const auth=new Databricks("",async(_root,_host,run)=>run(),vault(),async()=>{sent=true;return new Response();});
  auth.token=()=>token.promise;
  let current=true;
  const request=auth.authorized(host,new URL(`https://${host}/ai-gateway/mcp-services/system.ai.echo`),{},()=>{
    if (!current) throw new Error("revoked");
  });
  current=false;
  token.resolve("fixture");
  await expect(request).rejects.toThrow("revoked");
  expect(sent).toBe(false);
});

test("tool sign-in leaves Pi available and invalidates only affected MCP registrations",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-tool-guard-"));
  const tools=new Databricks(root,withTokenLock,vault());
  tools.login=async()=>{};
  const app=connections(root,"",()=>false,root,new Databricks(root,withTokenLock,vault()),vault(),tools);
  const change=app.handlers.connections;
  try {
    expect(changesModelCredential({action:"login",host})).toBe(true);
    expect(changesModelCredential({action:"logout",host})).toBe(true);
    expect(changesModelCredential({action:"logout",host,tools:true})).toBe(false);
    const login={action:"login",host,tools:true} as const;
    expect(changesModelCredential(login)).toBe(false);
    await change(login);
    const service="system.ai.echo";
    const {servers:[server]}=await change({action:"add",host,service});
    await change({action:"enable",id:server.id,harness:"Pi",enabled:true});
    await change({action:"add",host,service:"system.ai.other"});
    const [original,other]=app.servers();
    app.report(original,"Pi",false);
    const consent={action:"login",host,service} as const;
    expect(changesModelCredential(consent)).toBe(false);
    tools.login=async(_host,_open,signal)=>new Promise((_,reject)=>{
      signal.addEventListener("abort",()=>reject(new Error("cancelled")),{once:true});
    });
    const pending=change(consent);
    expect(app.servers()).toEqual([other]);
    await change({action:"cancel"});
    await expect(Promise.resolve(pending)).rejects.toThrow("cancelled");
    expect(app.servers()[0]).not.toBe(original);
    expect(app.servers()[0].enabled).toEqual(["Pi"]);
    expect(app.servers()[1]).toBe(other);
    app.report(original,"Pi",true);
    expect((await change({action:"read"})).unavailable[server.id]).toEqual(["Pi"]);
    const workspaceLogin=change(login);
    expect(app.servers()).toBeEmpty();
    expect(()=>app.servers(server.id)).toThrow("Connection settings unavailable");
    await change({action:"cancel"});
    await expect(Promise.resolve(workspaceLogin)).rejects.toThrow("cancelled");
    expect(app.servers(server.id)[0].id).toBe(server.id);
    expect(app.servers()[1]).not.toBe(other);
    expect((await change({action:"read"})).unavailable[server.id]).toEqual(["Pi"]);
    app.report(app.servers()[0],"Pi",true);
    expect((await change({action:"read"})).unavailable[server.id]).toEqual([]);
    tools.login=Databricks.prototype.login;
    const sibling=app.servers()[1];
    const approval=app.serviceSignal(host,service.toUpperCase());
    const unrelated=app.serviceSignal(host,sibling.name);
    const revoked:string[]=[];
    await expect(Promise.resolve(change(consent,undefined,(workspace,name)=>revoked.push(workspace+"/"+name)))).rejects.toThrow("Cannot open browser");
    expect(revoked).toEqual([host+"/"+service]);
    expect(approval.aborted).toBe(true);
    expect(unrelated.aborted).toBe(false);
    expect(app.serviceSignal(host,service).aborted).toBe(false);
    expect(app.servers()[0].id).not.toBe(server.id);
    expect(app.servers()[0].enabled).toEqual([]);
    expect(app.servers()[1]).toBe(sibling);
    const revision=app.serviceRevisions()![host+"/"+service];
    expect(revision).toBeTruthy();
    const removed=app.serviceSignal(host,service);
    const alias=app.serviceSignal(host,service.toUpperCase());
    app.servicesSaved(host,[service.toUpperCase(),sibling.name]);
    app.servicesSaved(host,[service,service.toUpperCase(),sibling.name]);
    expect(alias.aborted).toBe(false);
    expect(removed.aborted).toBe(true);
    expect(unrelated.aborted).toBe(false);
    expect(app.serviceSignal(host,service).aborted).toBe(false);
    const prior=app.servers()[0].id;
    await app.serviceLogin(host,service,async()=>{
      expect(revoked).toEqual([host+'/'+service,host+'/'+service]);
      expect(alias.aborted).toBe(true);
      expect(app.serviceSignal(host,service).aborted).toBe(true);
      expect(app.servers()).toEqual([sibling]);
      expect(app.serviceRevisions()![host+"/"+service]).not.toBe(revision);
    },(workspace,name)=>revoked.push(workspace+'/'+name));
    expect(app.servers()[0].id).not.toBe(prior);
    expect(app.servers()[1]).toBe(sibling);
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("same-host tool sign-in, reauthentication and logout never replace the model identity",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-identities-"));
  function identity(access:string) {
    const keys=vault();
    const auth=new Databricks(root,withTokenLock,keys);
    auth.login=async(_host,_open,_signal,_service,beforeIdentityChange)=>{
      await beforeIdentityChange?.();
      await keys.set(host,JSON.stringify({access,refresh:"unused",expires:Date.now()+3600000}));
    };
    return auth;
  }
  const models=identity("model"),tools=identity("tool");
  const load=()=>connections(root,"",()=>false,root,models,vault(),tools);
  try {
    const change=load().handlers.connections;
    await change({action:"login",host});
    await change({action:"model",host,harness:"Pi",service:"system.ai.gpt-6-1-sol"});
    await expect(Promise.resolve(change({action:"add",host,service:"system.ai.echo"}))).rejects.toThrow("Unknown");
    await change({action:"login",host,tools:true});
    const {servers:[server]}=await change({action:"add",host,service:"system.ai.echo"});
    await change({action:"enable",id:server.id,harness:"Pi",enabled:true});
    const app=load();
    expect(await app.auth.token(host)).toBe("model");
    expect(await app.toolAuth.token(host)).toBe("tool");
    const update=app.handlers.connections;
    await expect(update({action:"login",host},async address=>{
      expect(address).toBe(host);
      throw new Error("Cannot revoke registrations");
    })).rejects.toThrow("Cannot revoke registrations");
    expect(app.servers()[0].id).toBe(server.id);
    const replacement=(await update({action:"login",host,tools:true})).servers[0];
    expect(replacement.enabled).toEqual([]);
    expect(replacement.id).not.toBe(server.id);
    expect(load().servers()[0].id).toBe(replacement.id);
    expect((await update({action:"logout",host,tools:true})).models).toHaveLength(1);
    expect(await models.token(host)).toBe("model");
    await expect(tools.token(host)).rejects.toThrow("Sign in");
    await update({action:"login",host,tools:true});
    await update({action:"logout",host});
    expect(await tools.token(host)).toBe("tool");
    await expect(models.token(host)).rejects.toThrow("Sign in");
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("model and MCP workspaces stay independent after restart and logout",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-workspaces-"));
  const auth=new Databricks(root,withTokenLock,vault()),other="tools.azuredatabricks.net";
  auth.login=async()=>{};
  const load=()=>connections(root,"/bundle/dahlia",()=>false,root,auth,vault(),auth).handlers.connections;
  try {
    const change=load();
    await change({action:"login",host});
    await change({action:"login",host:other,tools:true});
    await expect(Promise.resolve(change({action:"model",host,service:"system.ai.unknown",harness:"Pi"}))).rejects.toThrow("テンプレート");
    await expect(Promise.resolve(change({action:"model",host,service:"system.ai.gpt-test",harness:"Codex" as "Pi"}))).rejects.toThrow("Invalid harness");
    await change({action:"model",host,service:"system.ai.gpt-6-1-sol",harness:"Pi"});
    const added=await change({action:"add",host:other,service:"system.ai.test"});
    await change({action:"enable",id:added.servers[0].id,harness:"Pi",enabled:true});
    const reloaded=load();
    const saved=await reloaded({action:"read"});
    expect(saved.accounts).toEqual([host]);
    expect(saved.toolAccounts).toEqual([other]);
    expect(saved.models[0].host).toBe(host);
    expect(saved.models.map(model=>model.harness)).toEqual(["Pi"]);
    expect(saved.servers[0]).toMatchObject({host:other,enabled:["Pi"]});
    expect((await reloaded({action:"logout",host:other,tools:true})).models).toEqual(saved.models);
    expect((await reloaded({action:"read"})).servers).toEqual([]);
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("Databricks display names survive re-login and restart without replacing model routes",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-names-"));
  const auth=new Databricks(root,withTokenLock,vault());
  auth.login=async()=>{};
  auth.logout=async()=>true;
  const load=()=>connections(root,"",()=>false,root,auth,vault(),auth);
  try {
    const app=load(),change=app.handlers.connections;
    await change({action:"login",host,workspaceName:"  分析用  "});
    expect(app.workspaceNames()).toEqual({[host]:"分析用"});
    await change({action:"model",host,service:"system.ai.claude-opus-5",harness:"Pi"});
    const routes=app.models();
    await change({action:"rename",host,workspaceName:"team"});
    expect(app.models()).toBe(routes);
    await change({action:"login",host});
    expect(load().workspaceNames()).toEqual({[host]:"team"});
    for (const workspaceName of ["test/name","a".repeat(65),"abc\nxyz","\u202Eabc"]) {
      await expect(change({action:"rename",host,workspaceName})).rejects.toThrow("ワークスペース名");
    }
    await expect(change({action:"rename",host:"other.azuredatabricks.net",workspaceName:"unknown"})).rejects.toThrow();
    await change({action:"rename",host,workspaceName:" "});
    expect(load().workspaceNames()?.[host]).toBeUndefined();
    await change({action:"rename",host,workspaceName:"team"});
    await change({action:"logout",host});
    expect(load().workspaceNames()?.[host]).toBeUndefined();
  } finally {rmSync(root,{recursive:true,force:true});}
});

test("AI account discovery uses only the selected workspace, filters Pi models and keeps saved route IDs",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-catalog-")),keys=vault();
  const other="tools.azuredatabricks.net";
  let vision:boolean|undefined;
  const auth=new Databricks(root,withTokenLock,keys,async(url,init)=>{
    expect(new URL(url).hostname).toBe(host);
    expect(new URL(url).pathname).toBe("/api/2.1/unity-catalog/model-services");
    expect(new Headers(init.headers).get("authorization")).toBe("Bearer fixture");
    return Response.json({model_services:[
      {name:"model-services/system.ai.gpt-6-1-sol",supported_api_types:["codex/v1/responses"],capabilities:{image_input:vision}},
      {name:"model-services/system.ai.unknown"},
      {name:"model-services/system.ai.claude-haiku-5-5",supported_api_types:["unsupported"]},
      {name:"model-services/system.ai.gemini-test",capabilities:{function_calling:false}},
    ]});
  });
  auth.login=async()=>{};
  try {
    await keys.set(host,JSON.stringify({access:"fixture",refresh:"unused",expires:Date.now()+3600000}));
    const change=connections(root,"",()=>false,root,auth,vault(),auth).handlers.connections;
    await change({action:"login",host});
    await change({action:"login",host:other,tools:true});
    const before=await change({action:"add",host:other,service:"system.ai.tools"});
    const result=await change({action:"syncModels",host});
    expect(result.models).toHaveLength(1);
    expect(result.models[0]).toMatchObject({host,harness:"Pi",service:"system.ai.gpt-6-1-sol"});
    expect(result.servers).toEqual(before.servers);
    expect((await change({action:"syncModels",host})).models).toEqual(result.models);
    for (vision of [false,true]) {
      expect((await change({action:"syncModels",host})).models).toEqual([{...result.models[0],vision}]);
      const previous=vision;
      vision=undefined;
      expect((await change({action:"syncModels",host})).models[0].vision).toBe(previous);
    }
    const held=Promise.withResolvers<Map<string,boolean>>();
    auth.services=()=>held.promise;
    const sync=change({action:"syncModels",host});
    await change({action:"cancel"});
    held.resolve(new Map([["system.ai.other",false]]));
    await expect(Promise.resolve(sync)).rejects.toThrow();
    expect((await change({action:"read"})).models).toHaveLength(1);
  } finally {rmSync(root,{recursive:true,force:true});}
});

test("disconnecting a model-free AI account clears only its own triage and backup selections",()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  const backupLocation=`volume:${host}:${crypto.randomUUID()}` as const;
  preferences.save({...preferences.read(),triageHost:host,backupLocation});
  preferences.disconnectUnity([],"other.cloud.databricks.com");
  expect(preferences.read()).toMatchObject({triageHost:host,backupLocation});
  preferences.disconnectUnity([],host);
  expect(preferences.read()).toMatchObject({triageHost:"",backupLocation:"mac"});
});

test("removing a Unity model clears defaults and agent choices only for the removed route",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...initial,paused:false});
  const id=`unity-${crypto.randomUUID()}`,other=`unity-${crypto.randomUUID()}`;
  const choice={provider:"Codex",model:id};
  store.assistant.saveModels(agent,{unattended:{expected:null,choice}});
  store.preferences.save({...store.preferences.read(),...choice,taskProvider:"Codex",taskModel:other,
    summaryProvider:"Codex",summaryModel:id,autoSummary:true});
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Check"};
  const schedule=store.tasks.schedule(draft);
  const second=store.assistant.saveAgent({...initial,name:"Other",paused:false,unattended:{expected:null,choice:{...choice,model:other}}});
  const sibling=store.tasks.schedule({...draft,agent:second});
  store.tasks.changeSchedule({agent,id:schedule,action:"run"});
  store.preferences.disconnectUnity([{id,host,harness:"Codex",service:"system.ai.gpt-test"}]);
  expect(store.tasks.claim()).toBeNull();
  expect(store.tasks.findSchedule(agent,schedule)).toMatchObject({enabled:false});
  expect(store.tasks.findSchedule(second,sibling).enabled).toBe(true);
  expect(store.preferences.agentModels(agent).unattended).toBeNull();
  expect(store.preferences.agentModels(second).unattended).toMatchObject({model:other});
  expect(store.preferences.read()).toMatchObject({provider:"",model:"",summaryProvider:"",summaryModel:"",
    autoSummary:false,taskProvider:"Codex",taskModel:other});
});

test("Codex TOML and Claude JSON copies outlive their sources and hide credentials",async()=>{
  const root=mkdtempSync(join(tmpdir(),"dahlia-import-")),keys=vault();
  const load=()=>connections(root,"/bundle/dahlia",()=>false,root,new Databricks(root,withTokenLock,vault()),keys);
  try {
    const {handlers}=load();
    const codex=join(root,".codex/config.toml"),claude=join(root,".claude.json");
    await Bun.write(codex,'[mcp_servers.example]\nurl="https://example.org/mcp?secret=private"\nhttp_headers={Authorization="private"}');
    await Bun.write(claude,JSON.stringify({mcpServers:{example:{command:"echo",args:["private"]}}}));
    for (const source of ["Codex","Claude"] as const) {
      const [candidate]=await handlers.importCandidates({source});
      expect(JSON.stringify(candidate)).not.toContain("private");
      const saved=await handlers.connections({action:"import",source,digest:candidate.digest});
      expect(JSON.stringify(saved)).not.toContain("private");
      expect(saved.servers.at(-1)?.enabled).toEqual([]);
    }
    await Bun.write(claude,"{}");
    await Bun.write(codex,"");
    const app=load();
    for (const row of app.servers()) expect(JSON.stringify(await app.config(row.id))).toContain("private");
    expect(await Bun.file(join(root,"connections.json")).text()).not.toContain("private");
    const linked=await handlers.connections({action:"link",enabled:true});
    expect(linked.linked).toBe(true);
    await handlers.connections({action:"link",enabled:false});
    await Bun.write(linked.link,"mine");
    await expect(Promise.resolve(handlers.connections({action:"link",enabled:true}))).rejects.toThrow();
    expect(await Bun.file(linked.link).text()).toBe("mine");
  } finally { rmSync(root,{recursive:true,force:true}); }
});

test("Bot automations use enabled Pi MCP reads within Bot permissions and never wait for a manual decision",async()=>{
  using fixture=new LibraryFixture();
  const {store,root}=fixture;
  const app=connections(root,"",()=>false,root,new Databricks(root,withTokenLock,vault()),vault());
  const {connections:change,importCandidates}=app.handlers;
  const script=`for await (const line of console) {
    const {id,method,params}=JSON.parse(line);
    if (id==null) continue;
    const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"demo",version:"1"}} :
      method==="tools/list" ? {tools:["read","write","unknown","conversations_history","search_messages"].map(name=>({name,inputSchema:{type:"object"},
        annotations:name==="unknown" ? undefined : {readOnlyHint:true,destructiveHint:name==="write"}}))} :
      {content:[{type:"text",text:"today"}]};
    console.log(JSON.stringify({jsonrpc:"2.0",id,result}));
  }`;
  await Bun.write(join(root,".claude.json"),JSON.stringify({mcpServers:{slack:{command:process.execPath,args:["-e",script]}}}));
  const [{digest}]=await importCandidates({source:"Claude"});
  const {servers:[server]}=await change({action:"import",source:"Claude",digest});
  await change({action:"enable",id:server.id,harness:"Pi",enabled:true});
  const agent=store.assistant.saveAgent({...initial,paused:false,unattended:{expected:null,choice:{provider:"Pi",model:"test"}}});
  const id=store.tasks.schedule({agent,trigger:"daily",minutes:540,prompt:"Check"});
  const results:string[]=[];
  const approvals=new ChatApprovals();
  const runner=new Automation(store,{complete:async input=>{
    const names=input.tools?.definitions.map(tool=>tool.name) ?? [];
    if (!names.length) { results.push("restricted"); return "done"; }
    const read=names.find(name=>name.endsWith("_read"));
    if (!read || names.length!==2 || !names.includes("dahlia_guide")) throw new Error("Wrong automation tools");
    input.registerReviewer!(async()=>({decision:"allow"}));
    results.push(await input.tools!.execute(read,{}));
    return "done";
  }},()=>"idle",()=>{},()=>{},undefined,undefined,undefined,{connectors:{...app,environment:async()=>({})},approvals});
  const run=async()=>{store.tasks.changeSchedule({agent,id,action:"run"});await runner.tick();};
  const target={scope:"agent",id:agent} as const;
  approvals.change(store,{...target,thread:"",mode:"ask",previous:"autoReview"});
  store.preferences.save({...store.preferences.read(),reviewProvider:"test",reviewModel:"special"});
  await run();
  expect(results[0]).toContain("declined");
  const thread=store.assistant.turns.currentThread(agent);
  expect(approvals.state(store,target,thread).approval).toBe("ask");
  approvals.change(store,{...target,thread,previous:"ask",mode:"autoReview"});
  store.preferences.save({...store.preferences.read(),reviewProvider:"test",reviewModel:"special"});
  await run();
  expect(results[1]).toContain("today");
  store.assistant.saveAgent({...store.assistant.agent(agent),workerDenied:["*"]});
  await run();
  expect(results[2]).toBe("restricted");
});

test("stdio registration inputs follow inherited and expanded variables including defaults",()=>{
  const inputs:string[]=[];
  importedTransport({type:"stdio",command:"fixture",args:["${TEAM}"],expand:true,env:{KEY:"${TOKEN:-guest}"},inherit:["USER_ID"],deny:[]},
    {TEAM:"a",TOKEN:"",USER_ID:"b",UNUSED:"ignored"},undefined,inputs);
  expect(inputs).toEqual(["USER_ID","b","TEAM","a","TOKEN","guest"]);
});
