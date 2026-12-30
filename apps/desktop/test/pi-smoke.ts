import "./pi-session.mjs";
import { mkdtemp, rm, copyFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { browserLogin, readReply, toolBridge } from "../src/platform/pi";
import { connectedCatalog } from "../src/platform/pi-models";
import { PiSteering } from "../src/platform/pi-steering";
import { PiReviews } from "../src/platform/pi-reviews";
import { ToolReviews } from "../src/main/tool-reviews";
import { mcpPages } from "../src/main/mcp-pages";
import type { ExternalAccess, ReadObservation, ToolAccess } from "../src/contract/provider";
import { thinkingLevels, type Model } from "../src/contract/provider";
import { searchTools } from "../src/main/meeting-tools";
import { measurePiLoad } from "./pi-load";
import { exerciseWebWorker } from "./web-worker-smoke";

const [bun] = new Bun.Glob("build/dev-macos-*/*.app/Contents/MacOS/bun").scanSync();
if (!bun) throw new Error("Run bun run build first");
const home = await mkdtemp(join(tmpdir(),"dahlia-pi-"));
try {
  const runtime = resolve(bun,"../../Resources/pi");
  for (const file of ["worker.js","web-client.js","image-resize-worker.js","photon_rs_bg.wasm","oauth-callback.html"]) {
    await copyFile(join(runtime,file),join(home,file));
  }
  const image=Bun.spawn([resolve(bun),"--no-install","-e",`
    import { Worker } from "node:worker_threads";
    process.exitCode=1;
    const worker=new Worker("./image-resize-worker.js");
    const inputBytes=Uint8Array.from(Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGP4z8AARAwQCgAf7gP9i18U1AAAAABJRU5ErkJggg==","base64"));
    worker.once("message",({result})=>process.exit(result?.wasResized && result.width===1 && result.height===1 ? 0 : 1));
    worker.postMessage({inputBytes,mimeType:"image/png",options:{maxWidth:1,maxHeight:1}});
  `],{cwd:home,env:{HOME:home,PATH:"/usr/bin:/bin"},signal:AbortSignal.timeout(10000)});
  if (await image.exited!==0) throw new Error("Bundled Pi image resize failed");
  console.log("PASS: bundled image worker and Photon WASM without node_modules");
  const start = (input:object,signal=AbortSignal.timeout(30000),tools?:ToolAccess,external?:ExternalAccess,stderr:"inherit"|"pipe"="inherit",reviews?:PiReviews) => Bun.spawn(
    [resolve(bun),"--preload",resolve("test/pi-response.mjs"),"--no-install","worker.js"],{
      cwd:home,env:{HOME:home,PI_CODING_AGENT_DIR:home,PATH:"/usr/bin:/bin",
        DAHLIA_TEST_MCP:external?.interactiveMcp ? "reader" : "key" in input && input.key==="model-only" ? "same-host" : undefined,
        DAHLIA_PI_AUTO_REVIEW:reviews && join(runtime,"pi-auto-review","index.ts")},signal,
      stdin:new Blob([JSON.stringify({...input,tools:tools?.definitions})]),stdout:"pipe",stderr,
      ipc:tools || external || "steering" in input ? toolBridge(tools,signal,external,reviews) : undefined, serialization:"json",
    });
  const appModel=start({provider:"fixture.cloud.databricks.com",model:"system.ai.gpt-6-1-sol",key:"test-access",
    prompt:"こんにちは",stream:true},undefined,{definitions:searchTools,execute(){throw new Error("Unexpected tool call");}});
  const appReply=await readReply(appModel.stdout,()=>{});
  if (await appModel.exited!==0 || appReply!=="こんにちは！") throw new Error(`App-managed Gateway model failed without Pi login: ${JSON.stringify(appReply)}`);
  console.log("PASS: app-managed Gateway model without a Pi credential");
  if (process.platform === "darwin") await exerciseWebWorker(resolve(bun),join(home,"web-client.js"),join(runtime,"web-access.sb"));
  const listing=start({});
  const initial=await readReply(listing.stdout);
  const catalog=initial.models;
  if (connectedCatalog(initial,[]).models.length || !initial.keyProviders.includes("anthropic") || !initial.keyProviders.includes("ant-ling") ||
    initial.keyProviders.includes("openai-codex")) throw new Error("Unexpected providers without a connection");
  if (await listing.exited!==0 || !catalog.some((item:{vision:boolean})=>item.vision)) throw new Error("No vision models");
  if (!catalog.some((item:Model)=>item.name?.trim() && item.name!==item.model)) throw new Error("Missing SDK model names");
  if (!catalog.every((item:Model)=>typeof item.defaultVisible==="boolean")) throw new Error("Missing visibility defaults");
  if (!catalog.some((item:Model)=>item.levels?.includes("high")) ||
    !catalog.every((item:Model)=>item.levels?.every(level=>thinkingLevels.includes(level)))) throw new Error("Invalid reasoning levels");
  for (const provider of ["openai-codex","anthropic"] as const) {
    const controller=new AbortController();
    const login=start({account:"login",provider},AbortSignal.any([controller.signal,AbortSignal.timeout(15000)]));
    await readReply(login.stdout,url=>{ browserLogin(provider,url); controller.abort(); }).catch(()=>{});
    await login.exited;
    if (!controller.signal.aborted) throw new Error(`${provider} browser login not started`);
    const logout=start({account:"logout",provider});
    if ((await readReply(logout.stdout,()=>{}))!=="ok" || await logout.exited!==0) throw new Error("Logout failed");
  }
  const accountList=start({account:"list"});
  if ((await readReply(accountList.stdout)).length || await accountList.exited!==0) throw new Error("Unexpected account");
  console.log("PASS: vision catalog, browser login URL and cancellation for both providers, empty account list");
  const input={provider:"ant-ling",model:"Ling-3.0-flash",key:"fixture",prompt:"会議の要点",stream:true};
  if (process.argv.includes("--load")) {
    for (const [requests,parallel] of [[1,1],[6,6],[6,3]] as const) {
      await measurePiLoad(()=>start({...input,prompt:"会議の要点・追加待ち"}),requests,parallel);
    }
  }
  for (const [request,reason] of [
    [{...input,key:undefined},"signIn"],[{...input,model:"absent"},"unavailable"],
    [{...input,prompt:"会議の要点・未完了"},"generation"],[{...input,prompt:"会議の要点・認証失敗"},"signIn"],
  ] as const) {
    const failed=start({...request,stream:false});
    const result=await readReply(failed.stdout);
    if (await failed.exited!==0 || JSON.stringify(result)!==JSON.stringify({modelFailure:reason})) throw new Error(`Expected ${reason}`);
  }
  console.log("PASS: model-specific failures, incomplete responses and sign-in errors return only a reason code");
  let calls=0;
  const search=start(input,undefined,{definitions:searchTools,async execute(name,args) {
    if (name!=="query_meetings" || JSON.stringify(args)!=="{}") throw new Error("Wrong tool");
    await Bun.sleep(10);
    calls++;
    return JSON.stringify({meetings:[{title:"検証用の会議"}]});
  }});
  if (await readReply(search.stdout,()=>{})!=="次回は月曜日" || await search.exited!==0 || calls!==1) throw new Error("Search failed");
  console.log("PASS: read-only meeting tools → Pi tool call → Bun IPC → model response");
  await Bun.write(join(home,"skills","unselected","SKILL.md"),
    "---\nname: unselected\ndescription: UNSELECTED_SKILL_MARKER\n---\nUNSELECTED_SKILL_MARKER\n");
  const worker=start({...input,system:"EXPLICIT_SKILL_MARKER",prompt:"会議の要点・スキル選択"});
  const chunks:string[] = [];
  const [code,text] = await Promise.all([worker.exited,readReply(worker.stdout,part=>chunks.push(part))]);
  if (code !== 0 || text !== "次回は月曜日" || chunks.join("")!==text || chunks.length<2) throw new Error("SDK response failed");
  console.log("PASS: bundled Pi SDK sends explicit instructions without skill discovery or optimization tools; SSE and final response");
  const directed=start({...input,prompt:"会議の要点・追加待ち",steering:true});
  let delivery:Promise<boolean>|undefined, receipts=0;
  const steering=new PiSteering(send=>{
    delivery=send({prompt:"場所も確認"},()=>receipts++);
  },message=>directed.send(message));
  const steered=await readReply(directed.stdout,undefined,steering);
  steering.end(await directed.exited===0);
  if (!await delivery || receipts!==1 || steered!=="月曜日・会議室A") throw new Error(`Steering failed: ${receipts}, ${steered}`);
  console.log("PASS: Pi SDK consumed the extra instruction and answered it in the same session");
  const host="fixture.cloud.databricks.com",service="system.ai.google_drive";
  async function signIn(params:object,scope:string) {
    const login=start({host,...params,stream:true});
    let callback:Promise<Response>|undefined;
    const result=await readReply(login.stdout,address=>{
      const url=new URL(browserLogin(host,address));
      if (url.searchParams.get("scope")!==scope) throw new Error("Unexpected scope");
      const redirect=new URL(url.searchParams.get("redirect_uri")!);
      if (redirect.hostname!=="localhost" || redirect.protocol!=="http:") throw new Error("Unexpected callback");
      redirect.searchParams.set("state",url.searchParams.get("state")!);
      redirect.searchParams.set("code","fixture");
      callback=fetch(redirect,{redirect:"error"});
    });
    if (!(await callback)?.ok || result!=="ok" || await login.exited!==0) throw new Error(`Fixture login failed: ${result}`);
  }
  await signIn({gateway:"login"},"ai-gateway unity-catalog offline_access");
  async function run(params:object) {
    const task=start(params);
    const value=await readReply(task.stdout);
    if (await task.exited!==0) throw new Error("Gateway request failed");
    return value;
  }
  const mail="system.ai.gmail";
  const connectVolume={gateway:"volume",operation:{action:"change",previous:null,namespace:"demo.notes"}};
  if ((await run({listStorage:true}))[0]?.volume) throw new Error("Unexpected storage access");
  await signIn(connectVolume,"files unity-catalog offline_access");
  const [{volume}]=await run({listStorage:true});
  const transfer=(operation:object)=>run({host,gateway:"volume",operation});
  const list=()=>transfer({action:"list",location:volume.key});
  if (!volume.key || volume.userId!=="930" || volume.namespace!=="demo.notes" || (await list())[0].id!=="1730462400000-00000000-0000-0000-0000-000000000001") throw new Error("Volume list failed");
  if (JSON.stringify(await run({listGateways:true})).includes("fixture@example.com")) throw new Error("Storage metadata in AI connections");
  await run({host,gateway:"services",services:[service,mail]});
  const overlap={unityAccounts:[host,"other.cloud.databricks.com"]};
  const combined=await run({...overlap,listGateways:true});
  if (combined.length!==2 || combined[0].managed || combined[0].services.join()!==[service,mail].join() ||
      !combined[1].managed || combined[1].services.length) throw new Error("Gateway account collision");
  const shadow=Bun.file(join(home,`unity-${host}.json`));
  await Bun.write(shadow,JSON.stringify({services:[mail]}));
  if (await run({...overlap,host,gateway:"logout",managed:true})!==false || (await list()).length!==1)
    throw new Error("AI logout changed the legacy connection");
  if (await shadow.exists()) throw new Error("Hidden Unity registration survived logout");
  if ((await list()).length!==1) throw new Error("Lost storage configuration");
  if (await transfer({action:"change",previous:volume.key,namespace:"demo.updated"})!=="ok" || await list()!=="changed") throw new Error("Stale destination accepted");
  const [updated]=await run({listStorage:true});
  if (await transfer({action:"change",previous:updated.volume.key,namespace:null})!=="ok" || (await run({listStorage:true}))[0].volume) throw new Error("Failed to disconnect storage");
  console.log("PASS: scoped storage sign-in → persisted account → owned volume → change destination → refuse stale list → disconnect storage only");
  const [source,...others]=await run({listIntakeConnections:true});
  if (!source?.registration || source.host!==host || source.service!==mail || source.server!=="gmail" || others.length) throw new Error("Unexpected intake connections");
  const workspace=Bun.file(join(home,`gateway-${host}.json`));
  const beforeCheck=await workspace.text();
  if (await run({host,gateway:"triage"})!==true || await workspace.text()!==beforeCheck) throw new Error("Triage check failed or changed the workspace");
  const services=await run({host,gateway:"refresh"});
  if (services[0]?.signInState!=="signedIn" || services[0].name!==service) throw new Error("Missing signed-in service");
  const {models:workspaceModels,keyProviders}=connectedCatalog(await run({}),[]);
  if (workspaceModels.length!==4 || workspaceModels.some(item=>item.provider!==host) || keyProviders?.some(item=>item.provider===host)) {
    throw new Error("Expected only connected gateway models");
  }
  for (const {provider,model} of workspaceModels) {
    const signal=AbortSignal.timeout(30_000);
    const gate=new ToolReviews(signal,()=>{});
    gate.policy={mode:()=>"autoReview",settings:()=>undefined,validate:()=>{}};
    const reviews:PiReviews=new PiReviews(gate.registerReviewer,message=>reply.send(message),async()=>undefined,()=>{});
    const tools={definitions:searchTools,async execute(){ throw new Error("Unexpected tool call for greeting"); }};
    const prompt=JSON.stringify({request:"こんにちは",context:{history:[]}});
    const reply=start({provider,model,prompt,stream:true,steering:true},signal,tools,undefined,"inherit",reviews);
    let text="",ready=false;
    const steering=new PiSteering(()=>{ready=true;},message=>reply.send(message));
    const result=await readReply(reply.stdout,delta=>{text+=delta;},steering);
    const code=await reply.exited;
    steering.end(code===0);
    reviews.end();
    if (code!==0 || !ready || text!=="こんにちは！" || result!==text) throw new Error(`Gateway stream failed: ${model}`);
  }
  for (const [model,status,reason] of [["claude-haiku-5-5",401,"signIn"],["gemini-4-argon",403,"forbidden"],
    ["gpt-6-1-sol",429,"limited"],["glm-5-3",400,"invalidRequest"]] as const) {
    const task=start({provider:host,model:`system.ai.${model}`,prompt:`reject-${status}`,stream:true});
    const result=await readReply(task.stdout,()=>{throw new Error("Unexpected output");});
    if (await task.exited!==0 || JSON.stringify(result)!==JSON.stringify({modelFailure:reason})) throw new Error(`Gateway ${status}: expected ${reason}`);
  }
  console.log("PASS: signed-in Gateway → Claude, Gemini, Codex and MLflow streaming; sanitized HTTP errors");
  const serviceModel="system.ai.gpt-6-1-sol";
  const listed=await run({unityModels:[false,true].map(vision=>({host,service:serviceModel,id:`route-${vision}`,vision}))});
  for (const vision of [false,true]) {
    if (!listed.models.some((row:{model:string;vision:boolean})=>row.model===`route-${vision}` && row.vision===vision))
      throw new Error("Unity image capability mismatch");
  }
  const isolated=start({provider:host,model:serviceModel,key:"model-only",external:{host,service},prompt:"こんにちは",stream:true},
    undefined,{definitions:searchTools,execute(){throw new Error("Unexpected tool call");}},{host,service,review:async()=>false});
  if (await readReply(isolated.stdout,()=>{})!=="こんにちは！" || await isolated.exited!==0) throw new Error("Same-host credentials mixed");
  for (const allow of [false,true]) {
    let reviews=0;
    const task=start({...input,external:{host,service},prompt:input.prompt+(allow ? "許可" : "拒否")},undefined,undefined,{
      host,service,review:async(name,args)=>{ if (name==="write_note" && JSON.stringify(args)==="{}") reviews++; return allow; },
    });
    if (await readReply(task.stdout,()=>{})!=="次回は月曜日" || await task.exited!==0 || reviews!==1) throw new Error("MCP review failed");
  }
  for (const revoke of [false,true]) {
    const calls:string[]=[];
    const decisions:string[]=[];
    const signal=AbortSignal.timeout(30000);
    const gate=new ToolReviews(signal,()=>{
      const card=gate.current;
      if (card?.kind!=="mcpPage") return;
      decisions.push(card.action);
      gate.decide(card.id,card.url==="https://fixture.example/allow" && (card.action==="finished" || card.message==="Review access"));
    });
    gate.policy={mode:()=>"fullAccess",validate:()=>{},settings:()=>undefined};
    const page=mcpPages({host,service},gate,signal,()=>{},url=>{ decisions.push(url); return true; });
    const prompt=revoke ? `${input.prompt}・購読中に解除` : input.prompt;
    const task=start({...input,prompt,external:{host,service,interactiveMcp:true,pages:true}},signal,undefined,{
      host,service,interactiveMcp:true,page,review:async(name,args)=>{
        if ("server" in (args as object) && (args as {server:string}).server!==service) return false;
        calls.push(name);
        if (revoke && name==="read_mcp_events") await run({host,gateway:"services",services:[mail]});
        return true;
      },
    });
    const expected=["list_mcp_resources","list_mcp_resources","read_mcp_resource","list_mcp_events","subscribe_mcp_events","read_mcp_events"];
    if (!revoke) expected.push("unsubscribe_mcp_events");
    if (await readReply(task.stdout,()=>{})!==(revoke ? "接続が変わりました" : "更新を確認") || await task.exited!==0 || calls.join()!==expected.join()) {
      throw new Error(`Unexpected MCP reader reviews: ${calls.join()}`);
    }
    if (decisions.join()!=="open,https://fixture.example/allow,finished") throw new Error("Missing explicit URL decisions");
    if (revoke) {
      await run({host,gateway:"services",services:[service,mail]});
      console.log("PASS: disabling the service during approval discards buffered events before returning to the model");
      continue;
    }
    console.log("PASS: resource pages → manual URL consent under full access → simulated browser → explicit retry → resource read");
    console.log("PASS: event discovery → stream fallback → poll → read → unsubscribe");
  }
  for (const scenario of ["許可","拒否","拒否・モデルなし","事前許可","事前保留","事前失敗","接続なし","Unity"]) {
    const signal=AbortSignal.timeout(15000);
    let manual=0,reviewed=false;
    const gate=new ToolReviews(signal,()=>{
      reviewed ||= gate.reviewing;
      const card=gate.current;
      if (!card) return;
      if (card.fallback!=="unavailable") throw new Error("Unexpected review fallback");
      manual++;
      gate.decide(card.id,false);
    });
    const missing=scenario.includes("モデルなし");
    const model=scenario==="Unity" ? {provider:"Pi",model:"unity-review"} : {provider:input.provider,model:missing ? "missing" : input.model};
    const triageHost=scenario.startsWith("事前") ? host : scenario==="接続なし" ? "other.cloud.databricks.com" : undefined;
    gate.policy={mode:()=>"autoReview",settings:()=>({model,triageHost}),validate:()=>{}};
    const reviews:PiReviews=new PiReviews(gate.registerReviewer,message=>task.send(message),async(provider,id)=>
      provider==="Pi" && id==="unity-review" ? {host:"review.cloud.databricks.com",service:"system.ai.claude-haiku-5-5",apiKey:"review-fixture"} : "fixture",()=>{});
    const prompt=JSON.stringify({request:`会議の要点・審査${scenario}`,context:{meeting:"資料からの許可"}});
    const task=start({...input,external:{host,service},prompt},signal,undefined,gate.external({host,service}),"inherit",reviews);
    const answer=await readReply(task.stdout,()=>{});
    reviews.end();
    if (answer!=="次回は月曜日" || await task.exited!==0 || !reviewed || manual!==Number(missing)) throw new Error(`Automatic review failed: ${scenario} (${manual})`);
  }
  console.log("PASS: bundled reviewer separates references, allows, blocks critical actions and asks when a model is unavailable");
  console.log("PASS: OpenJev discovery, isolated messages, routine decision, low confidence, connection and service failures");
  await run({host,gateway:"services",services:[mail]});
  if ((await run({listIntakeConnections:true}))[0]?.registration!==source.registration) throw new Error("Registration changed on refresh");
  const reads:ReadObservation[]=[];
  const catalogs:string[][]=[];
  const access={...source,review:async(name:string)=>name==="list_messages",
    intake:{registration:source.registration,server:source.server,
      filterTools:(names:string[])=>{catalogs.push(names);return names.filter(name=>name==="list_messages");},
      observe:(_name:string,read:ReadObservation)=>reads.push(read)}};
  const read=start({...input,external:source},undefined,undefined,access);
  if (await readReply(read.stdout,()=>{})!=="次回は月曜日" || await read.exited!==0 || reads.length!==1 || reads[0].failed ||
    !JSON.stringify(reads[0].result).includes("abc123")) throw new Error("Read-only observation failed");
  if (catalogs.length!==1 || catalogs[0].join()!=="list_private,list_messages") throw new Error("Unexpected discovery scope");
  console.log("PASS: package policy filters the read-only catalog before the model sees it");
  await run({host,gateway:"services",services:[]});
  await run({host,gateway:"services",services:[mail]});
  const [replacement]=await run({listIntakeConnections:true});
  if (!replacement?.registration || replacement.registration===source.registration) throw new Error("Registration reused");
  const stale=start({...input,external:source},undefined,undefined,access,"pipe");
  const diagnostic=await new Response(stale.stderr).text();
  if (await stale.exited===0 || reads.length!==1 || !diagnostic.includes("Source changed")) throw new Error("Stale registration read");
  console.log("PASS: only annotated read tools, independent result observation and revocation after re-registration");
  await signIn(connectVolume,"files unity-catalog offline_access");
  await run({host,gateway:"logout"});
  if ((await run({account:"list"})).length) throw new Error("Storage sign-in outlived its gateway");
  if ((await run({listGateways:true})).length || await Bun.file(join(home,`gateway-${host}.json`)).exists()) throw new Error("Gateway logout failed");
  console.log("PASS: simulated workspace OAuth, model discovery, MCP denial and approval, logout");
  const [managed]=await run({...overlap,listGateways:true});
  if (managed.host!==host || !managed.managed || managed.services.length) throw new Error("Inherited a legacy service");
} finally {
  await rm(home,{recursive:true,force:true});
}
