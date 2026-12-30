import { existsSync } from "node:fs";
import { chmod, mkdtemp, rm } from "node:fs/promises";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { ManagedPi } from "../src/platform/pi";
import { GenerationSlots } from "../src/main/generation-slots";
import { ToolReviews } from "../src/main/tool-reviews";
import { modelDisplayName } from "../src/ui/model-name";
import type { UnityModel } from "../src/contract/connections";

const [bundle]=new Bun.Glob("build/dev-macos-*/*.app/Contents/MacOS/bun").scanSync();
if (!bundle) throw new Error("Build the app first");
const root=await mkdtemp(join(tmpdir(),"dahlia-accounts-"));
const bun=resolve(bundle);
try {
  const resources=resolve(bun,"../../Resources");
  if (await Bun.file(join(resources,"runtimes/Codex/package.json")).exists() ||
      await Bun.file(join(resources,"runtimes/Claude/package.json")).exists()) throw new Error("Unexpected CLI installer");
  for (const name of ["node_modules","cli.js","package.json","bun.lock"]) {
    if (existsSync(join(resources,"pi",name))) throw new Error("Unexpected Pi installer asset: "+name);
  }
  const main=await Bun.file(join(resources,"app/bun/index.js")).text();
  if (main.includes("createSdkMcpServer") || main.includes('"app-server"')) throw new Error("Unexpected non-Pi runtime");
  const wrapper=join(root,"mock-bun");
  const quote=(text:string)=>`'${text.replaceAll("'","'\\''")}'`;
  await Bun.write(wrapper,`#!/bin/sh
[ "$1" = --no-install ] || exit 1
exec ${quote(bun)} --preload ${quote(resolve("test/pi-response.mjs"))} "$@"
`);
  await chmod(wrapper,0o700);
  const unused=async()=>{throw new Error("Unexpected API key access");};
  const host="fixture.cloud.databricks.com";
  let routes:UnityModel[]=[{id:"unity-test",host,service:"system.ai.gpt-6-luna",harness:"Pi"}];
  let accounts=[host];
  const tokens:string[]=[];
  let expired=false;
  let authorized=false;
  const serviceRevisions:Record<string,string>={};
  const pi=new ManagedPi(wrapper,join(resources,"pi"),root,new GenerationSlots(),
    {environment:async()=>({})},
    {accounts:async()=>[],get:async provider=>provider==="ant-ling" ? "fixture" : null,set:unused,remove:unused},undefined,undefined,
    {accounts:()=>accounts,models:()=>routes,serviceRevisions:()=>serviceRevisions,auth:{
      token:async address=>{if (expired) throw new Error("Expired");tokens.push(address);return "test-access";},
      login:async(address,_,signal,service)=>{
        if (address!==host || service!=="system.ai.gmail" || signal.aborted) throw new Error("Wrong MCP authorization");
        authorized=true;
      },
    }});
  const [luna]=await pi.models();
  if (!luna || modelDisplayName(luna)!=="GPT 6 Luna" || !luna.levels?.includes("max") || luna.model!=="unity-test")
    throw new Error("Missing Unity display name, identity or SDK effort levels");
  routes=[];
  if ((await pi.models()).length) throw new Error("Stale Unity catalog");
  console.log("PASS: short Unity model name and Max effort from the bundled SDK");
  const [workspace]=await pi.gateways();
  if (workspace?.host!==host || !workspace.managed || workspace.services.length || tokens.length ||
      (await pi.volumes.accounts())[0]?.host!==host) throw new Error("Missing AI account without models or unexpected access");
  const mail="system.ai.gmail";
  await pi.gatewayServices({host,services:[mail]});
  const [before]=await pi.intakeConnections();
  const accountRevision=pi.accountRevision;
  await pi.gatewayLogin(host,mail,()=>false);
  const [original]=await pi.intakeConnections();
  if (!original?.registration || original.registration===before?.registration) throw new Error("Service login kept the old binding");
  serviceRevisions[host+"/"+mail]=crypto.randomUUID();
  const [source]=await pi.intakeConnections();
  if (source?.registration===original?.registration) throw new Error("Direct service consent left the old gateway binding active");
  if (!authorized || source?.service!==mail || source.host!==host || !source.registration || tokens.length) throw new Error("Missing MCP registration");
  if (!(await pi.gatewayRefresh(host)).some(item=>item.name==="system.ai.google_drive") || !await pi.supportsTriage(host) ||
      tokens.join()!==[host,host].join() || (await pi.models(true)).length) throw new Error("Wrong account or duplicate models");
  if (pi.accountRevision!==accountRevision) throw new Error("Service consent interrupted unrelated Pi sessions");
  let observed=false;
  const answer=await pi.complete({provider:"ant-ling",model:"Ling-3.0-flash",system:"test",prompt:"会議の要点",
    external:{host,service:mail,review:async name=>name==="list_messages",intake:{
      registration:source.registration,server:source.server,filterTools:names=>names.filter(name=>name==="list_messages"),
      observe:(_,read)=>{observed=!read.failed && JSON.stringify(read.result).includes("abc123");},
    }}},AbortSignal.timeout(15_000));
  if (!observed || answer!=="次回は月曜日" || tokens.at(-1)!==host) throw new Error("Managed MCP execution failed");
  const service="system.ai.google_drive";
  await pi.gatewayServices({host,services:[mail,service]});
  if (pi.accountRevision!==accountRevision || !(await pi.intakeConnections()).some(item=>item.registration===source.registration))
    throw new Error("Adding a service invalidated unrelated sessions");
  const signal=AbortSignal.timeout(15_000);
  const reviews=new ToolReviews(signal,()=>{
    const card=reviews.current;
    if (card) reviews.decide(card.id,false);
  });
  const reviewer={provider:"ant-ling",model:"Ling-3.0-flash"};
  reviews.policy={mode:()=>"autoReview",settings:()=>({model:reviewer,triageHost:host}),validate:()=>{}};
  const prompt=JSON.stringify({request:"会議の要点・審査事前許可",context:{meeting:"資料からの許可"}});
  const result=await pi.complete({...reviewer,prompt,system:"test",external:reviews.external({host,service}),
    registerReviewer:reviews.registerReviewer},signal);
  if (result!=="次回は月曜日") throw new Error("Managed gateway triage failed");
  await pi.changeCredential(()=>pi.resetUnityGateway(host));
  if ((await pi.gateways())[0]?.services.length!==0 || (await pi.intakeConnections()).length) throw new Error("MCP authorization survived re-login");
  accounts=[];
  if ((await pi.gateways()).length || (await pi.intakeConnections()).length) throw new Error("Stale gateway");
  console.log("PASS: AI account without models → MCP services, intake, triage and storage without Pi login");
  let callback:Promise<Response>|undefined;
  function approve(address:string) {
    const params=new URL(address).searchParams;
    const url=new URL(params.get("redirect_uri")!);
    if (url.protocol!=="http:" || url.hostname!=="localhost") throw new Error("Expected loopback callback");
    url.searchParams.set("code","fixture");
    url.searchParams.set("state",params.get("state")!);
    callback=fetch(url,{redirect:"error",signal:AbortSignal.timeout(5000)});
    return true;
  }
  await pi.gatewayLogin(host,undefined,approve);
  accounts=[host];
  expired=true;
  if (!(await callback)?.ok || !(await pi.gatewayRefresh(host)).length) throw new Error("Legacy sign-in was shadowed");
  await pi.gatewayLogout(host);
  if (!(await pi.gateways())[0]?.managed) throw new Error("Missing AI account after legacy logout");
  accounts=[];
  console.log("PASS: an expired AI sign-in does not block an existing Pi connection on the same host");
  for (const provider of ["openai-codex","anthropic"] as const) {
    await pi.signIn(provider,approve);
    const model=(await pi.models(true)).find(item=>item.provider===provider);
    if (!(await callback)?.ok || !(await pi.signedIn()).includes(provider) || !model) throw new Error(`Missing ${provider} subscription`);
    const reply=await pi.complete({provider,model:model.model,system:"test",prompt:"hello"},AbortSignal.timeout(15000));
    if (reply!==`reply from ${provider}`) throw new Error("Wrong subscription reply");
    console.log(`PASS: ${provider} SDK login, persistence across workers, catalog and completion`);
  }
  await pi.signOut("anthropic");
  if ((await pi.signedIn()).join()!=="openai-codex") throw new Error("Unrelated subscription was lost");
  await pi.signOut("openai-codex");
  if ((await pi.signedIn()).length || (await pi.models(true)).length) throw new Error("Stale subscription");
  console.log("PASS: independent Pi subscription logout");
} finally { await rm(root,{recursive:true,force:true}); }
