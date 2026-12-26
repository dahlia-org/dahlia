import { chmod, mkdtemp, rm } from "node:fs/promises";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { ManagedPi } from "../src/platform/pi";
import { GenerationSlots } from "../src/main/generation-slots";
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
  const main=await Bun.file(join(resources,"app/bun/index.js")).text();
  if (main.includes("createSdkMcpServer") || main.includes('"app-server"')) throw new Error("Unexpected non-Pi runtime");
  const wrapper=join(root,"mock-bun");
  const quote=(text:string)=>`'${text.replaceAll("'","'\\''")}'`;
  await Bun.write(wrapper,`#!/bin/sh
if [ "$1" = install ]; then exec ${quote(bun)} "$@"; fi
exec ${quote(bun)} --preload ${quote(resolve("test/pi-response.mjs"))} "$@"
`);
  await chmod(wrapper,0o700);
  const unused=async()=>{throw new Error("Unexpected API key access");};
  let routes:UnityModel[]=[{id:"unity-test",host:"fixture.cloud.databricks.com",service:"system.ai.gpt-6-luna",harness:"Pi"}];
  const pi=new ManagedPi(wrapper,join(resources,"pi"),root,new GenerationSlots(),
    {read:()=>({managed:true}),registry:()=>"",environment:async()=>({})},
    {accounts:async()=>[],get:async()=>null,set:unused,remove:unused},undefined,undefined,undefined,
    {models:()=>routes,auth:{token:unused}});
  await pi.install();
  const [luna]=await pi.models();
  if (!luna || modelDisplayName(luna)!=="GPT 6 Luna" || !luna.levels?.includes("max") || luna.model!=="unity-test")
    throw new Error("Missing Unity display name, identity or SDK effort levels");
  routes=[];
  if ((await pi.models()).length) throw new Error("Stale Unity catalog");
  console.log("PASS: short Unity model name and Max effort from the bundled SDK");
  for (const provider of ["openai-codex","anthropic"] as const) {
    let callback:Promise<Response>|undefined;
    await pi.signIn(provider,address=>{
      const params=new URL(address).searchParams;
      const url=new URL(params.get("redirect_uri")!);
      if (url.protocol!=="http:" || url.hostname!=="localhost") throw new Error("Expected loopback callback");
      url.searchParams.set("code","fixture");
      url.searchParams.set("state",params.get("state")!);
      callback=fetch(url,{redirect:"error",signal:AbortSignal.timeout(5000)});
      return true;
    });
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
