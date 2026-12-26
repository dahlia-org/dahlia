import { chatModel } from "../src/main/chat-model";
import { expect, test } from "bun:test";
import { chmod, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { harnessName, ModelFailure, queuedConnection, type Turn } from "../src/contract/provider";
import { ManagedPi } from "../src/platform/pi";
import { generationLimit, GenerationSlots } from "../src/main/generation-slots";
import { Harnesses } from "../src/platform/harnesses";
import { generationModels } from "../src/main/generation-models";
import { codex } from "../src/platform/codex";
import { claude } from "../src/platform/claude";

const input={provider:"Codex",model:"fixture",prompt:"hello",system:"system"};
test("local harnesses are opt-in and never substitute for Pi accounts",async()=>{
  const runtime=new Harnesses(()=>({enablePi:false,enableCodex:false,enableClaude:false}));
  expect(await runtime.models(false)).toEqual([]);
  for (const provider of ["Codex","Claude"]) {
    expect(()=>runtime.complete({...input,provider},new AbortController().signal)).toThrow();
  }
  for (const provider of ["openai-codex","anthropic"]) {
    expect(harnessName({provider})).toBe("Pi");
    expect(runtime.complete({...input,provider},new AbortController().signal)).toBeUndefined();
  }
});

async function fixture(source:string,run:(path:string,signal:AbortSignal,turn:Turn)=>Promise<unknown>) {
  const dir=await mkdtemp(join(tmpdir(),"dahlia-cli-"));
  const path=join(dir,"fixture");
  try {
    await Bun.write(path,`#!${process.execPath}
const send=value=>console.log(JSON.stringify(value));
if (process.argv.includes("--version")) { console.log("codex-cli 0.179.0"); process.exit(); }
for await (const line of console) {
  const {method,id,params,type,request_id,message,result}=JSON.parse(line);
  ${source}
}`);
    await chmod(path,0o700);
    let output="";
    const steps:string[]=[];
    const delta=Object.assign((text:string)=>{output+=text;},{
      thinking(active:boolean,summary?:string) { steps.push(active ? "start" : summary ?? ""); },
    });
    const answer=await run(path,AbortSignal.timeout(4000),{input:{...input,thinking:"high",
      tools:{definitions:[{name:"lookup",description:"test",inputSchema:{type:"object"}}],execute:()=>""}},
      images:[],check(){},delta,execute:async name=>name==="lookup" ? "found" : undefined});
    expect(steps).toEqual(["start","Step preview"]);
    expect(answer).toBe("done");
    expect(output).toBe("done");
  } finally { await rm(dir,{recursive:true,force:true}); }
}

test("Codex isolated turn forwards only supplied tools and streams the final answer",()=>fixture(`
  if(method==="initialize") send({id,result:{}});
  if(method==="thread/start" && params.ephemeral && params.isolatedDynamicTools && params.dynamicTools[0].name==="lookup")
    send({id,result:{thread:{id:"t"}}});
  if(method==="turn/start" && params.effort==="high" && params.input[0].text==="hello") {
    send({id,result:{}});
    send({id:42,method:"item/tool/call",params:{tool:"lookup",arguments:{}}});
  }
  if(id===42 && result.contentItems[0].text==="found") {
    send({method:"item/started",params:{item:{type:"reasoning"}}});
    send({method:"item/completed",params:{item:{type:"reasoning",summary:["Step preview"]}}});
    send({method:"item/agentMessage/delta",params:{delta:"done"}});
    send({method:"item/completed",params:{item:{type:"agentMessage",text:"done"}}});
    send({method:"turn/completed",params:{turn:{status:"completed"}}});
  }
`,codex));

test("Claude SDK streams and completes through an external executable",()=>fixture(`
  if(type==="control_request") send({type:"control_response",response:{subtype:"success",request_id,response:{}}});
  if(type==="user" && message.content[0].text==="hello") {
    send({type:"stream_event",event:{type:"content_block_start",index:0,content_block:{type:"thinking",thinking:""}}});
    send({type:"stream_event",event:{type:"content_block_delta",index:0,delta:{type:"thinking_delta",thinking:"Step preview"}}});
    send({type:"stream_event",event:{type:"content_block_stop",index:0}});
    send({type:"stream_event",event:{type:"content_block_delta",delta:{type:"text_delta",text:"done"}}});
    send({type:"result",subtype:"success",is_error:false,result:"done"});
  }
`,claude));

test("canceled background turns release slots while shared model discovery continues",async()=>{
  const slots=new GenerationSlots();
  const gate=Promise.withResolvers<Record<string,string>>();
  let requests=0;
  const launch={read:()=>({binary:process.execPath}),environment:()=>{requests++;return gate.promise;}};
  const runtime=new Harnesses(()=>({enablePi:false,enableCodex:true,enableClaude:false}),{Codex:launch,Claude:launch});
  const controller=new AbortController();
  const {signal}=controller;
  const turns=Promise.allSettled(Array.from({length:generationLimit},()=>slots.run(signal,{background:true},
    async()=>runtime.complete({...input,background:true,thinking:"low"},signal))));

  const interactive=slots.run(AbortSignal.timeout(500),{},async()=>"ready");
  controller.abort();
  const shared=runtime.catalog("Codex");
  try {
    expect(await interactive).toBe("ready");
    for(const result of await turns) expect(result).toEqual({status:"rejected",reason:signal.reason});
  } finally {
    gate.reject(Error("end discovery"));
    await expect(shared).rejects.toThrow("Codex");
  }
  expect(requests).toBe(1);
});

test("catalog and turn use the configured binary and its environment",async()=>{
  const dir=await mkdtemp(join(tmpdir(),"dahlia-launch-"));
  const binary=join(dir,"custom codex");
  const previousPath=process.env.PATH;
  process.env.PATH="/usr/bin:/bin";
  try {
    await Bun.write(binary,`#!${process.execPath}
if(!process.env.PATH.split(":").includes("/opt/homebrew/bin")) process.exit(1);
if(process.env.DAHLIA_TEST_MARKER!=="codex") process.exit(1);
if(process.argv.includes("--version")) { console.log("codex-cli 0.179.0");process.exit(); }
for await(const line of console) {
  const {method,id,params}=JSON.parse(line);
  const result=method==="model/list" ? {data:[{model:"fixture",displayName:"Example",inputModalities:["text"],supportedReasoningEfforts:[]}]} :
    method==="thread/start" ? {thread:{id:"example"}} : {};
  if(id) console.log(JSON.stringify({id,result}));
  if(method==="turn/start"){
    if(params.effort!==undefined) process.exit(1);
    console.log(JSON.stringify({method:"item/completed",params:{item:{type:"agentMessage",text:"ok"}}}));
    console.log(JSON.stringify({method:"turn/completed",params:{turn:{status:"completed"}}}));
  }
}`);
    await chmod(binary,0o700);
    const runtime=new Harnesses(()=>({enablePi:false,enableClaude:false,enableCodex:true}),{
      Codex:{read:()=>({binary}),environment:async()=>({DAHLIA_TEST_MARKER:"codex"})},
      Claude:{read:()=>({}),environment:async()=>{throw Error();}},
    });
    expect((await runtime.models(false)).map(row=>row.model)).toEqual(["fixture"]);
    let dispatches=0;
    const onDispatch=()=>{dispatches++;};
    const unused=async()=>{throw Error("Unexpected Pi access");};
    const provider=new ManagedPi(process.execPath,dir,dir,new GenerationSlots(),{registry:()=>"",environment:unused},
      {accounts:unused,get:unused,set:unused,remove:unused},undefined,undefined,runtime);
    await expect(provider.complete({...input,background:true,thinking:"low",onDispatch},AbortSignal.timeout(3000))).rejects.toThrow("Pi");
    expect(dispatches).toBe(0);
    expect(process.env.DAHLIA_TEST_MARKER).toBeUndefined();
    await Bun.write(binary,`#!${process.execPath}
if(process.argv.includes("--version")) { console.log("codex-cli 0.179.0");process.exit(); }
for await(const line of console) {
  const {method,id,params}=JSON.parse(line);
  if(id) console.log(JSON.stringify({id,result:{thread:{id:"t"}}}));
  if(method==="turn/start") console.log(JSON.stringify({id:42,method:"item/tool/call",params:{tool:"lookup",arguments:{}}}));
}`);
    const controller=new AbortController();
    let invoked=false;
    const stalled=runtime.complete({...input,tools:{
      definitions:[{name:"lookup",description:"test",inputSchema:{}}],
      execute:()=>{invoked=true;controller.abort();return new Promise<string>(()=>{});},
    }},controller.signal);
    await expect(stalled!).rejects.toThrow();
    expect(invoked).toBe(true);
    const fallback={provider:"other",model:"backup"};
    const generate=generationModels({
      models:async()=>[...await runtime.models(false),fallback],
      complete:async(request,signal)=>String(await runtime.complete(request,signal) ?? "unexpected fallback"),
    },new AbortController().signal,()=>{});
    for (const source of ["process.exit(1)",'if(process.argv.includes("--version")) console.log("codex-cli 0.179.0");']) {
      await Bun.write(binary,`#!${process.execPath}\n${source}`);
      await expect(generate({primary:input,fallback},input)).rejects.toThrow("Codex");
    }
  } finally {
    if(previousPath===undefined) delete process.env.PATH;
    else process.env.PATH=previousPath;
    await rm(dir,{recursive:true,force:true});
  }
});

test("queued greetings and either end of a mixed thread require the same session and launch revision",()=>{
  const runtime={connectionId:"pi",accountRevision:1,complete:async()=>""};
  const pi={provider:"anthropic",model:"test"};
  expect(queuedConnection(runtime,"first",pi,pi)).toBe("pi");
  for (const models of [[input],[input,pi],[pi,{...input,provider:"Claude"}]]) {
    const saved=queuedConnection(runtime,"first",...models);
    expect(saved).not.toBe("pi");
    expect(queuedConnection(runtime,"second",...models)).not.toBe(saved);
    expect(queuedConnection({...runtime,accountRevision:2},"first",...models)).not.toBe(saved);
  }
});

test("a broken launch can be skipped for browsing but blocks generation for that harness",async()=>{
  const launch={read:()=>({binary:process.execPath}),environment:async()=>{throw Error("unavailable");}};
  const runtime=new Harnesses(()=>({enablePi:false,enableCodex:true,enableClaude:true}),{Codex:launch,Claude:launch});
  expect(await runtime.models(false)).toEqual([]);
  for (const key of ["Codex","Claude"] as const) await expect(runtime.catalog(key)).rejects.toThrow(key);
});

test("discovery failure never sends the primary input to a fallback",async()=>{
  const fallback={provider:"anthropic",model:"backup"};
  let sent=false;
  const generate=generationModels({
    async models(_,required) {
      if (required==="Codex") throw new ModelFailure("launch failed");
      return [fallback];
    },
    async complete(){sent=true;return "unexpected";}
  },new AbortController().signal,()=>{});
  await expect(generate({primary:input,fallback},input)).rejects.toThrow("launch failed");
  expect(sent).toBe(false);
});

test("old Codex and Claude routes cannot dispatch or silently switch to a Pi subscription",async()=>{
  const launch={read:()=>({binary:process.execPath}),environment:async()=>{throw Error("unavailable");}};
  const harnesses=new Harnesses(()=>({enablePi:false,enableCodex:true,enableClaude:true}),{Codex:launch,Claude:launch});
  const unused=async()=>{throw Error("Unexpected Pi access");};
  const model={id:`unity-${crypto.randomUUID()}`,host:"models.cloud.databricks.com",service:"system.ai.gpt-test",harness:"Codex" as const};
  const runtime=new ManagedPi(process.execPath,"","",new GenerationSlots(),{registry:()=>"",environment:unused},
    {accounts:unused,get:unused,set:unused,remove:unused},undefined,undefined,harnesses,
    {auth:{token:unused},models:()=>[model]});
  const choice={provider:"Codex",model:model.id};
  await expect(chatModel(runtime,choice)).rejects.toThrow("Pi");
  await expect(runtime.complete({...input,provider:"Claude"},AbortSignal.timeout(1000))).rejects.toThrow("Pi");
  let sent=false;
  const generate=generationModels({models:runtime.models.bind(runtime),async complete(){sent=true;return "unexpected";}},
    new AbortController().signal,()=>{});
  await expect(generate({primary:input,fallback:choice},input)).rejects.toThrow("Pi");
  expect(sent).toBe(false);
});

test("chat validation queries only the selected provider with or without cancellation",async()=>{
  for (const signal of [undefined,new AbortController().signal]) {
    const choice={provider:"openai-codex",model:"vision"};
    const selected=await chatModel({models:async(_,provider)=>provider===choice.provider ? [{...choice,vision:true}] : []},choice,true,signal);
    expect(selected.provider).toBe(choice.provider);
  }
});

test("generation tracks only used harnesses and queued transfers track both endpoints",async()=>{
  const pi={provider:"fixture",model:"primary"};
  const runtime={
    accountRevision:0,harnessRevisions:{Pi:0,Codex:0,Claude:0},
    models:async()=>[pi,input],
    async complete(){
      runtime.accountRevision++;
      runtime.harnessRevisions={...runtime.harnessRevisions,Codex:runtime.accountRevision};
      return "summary";
    },
  };
  const mixed=()=>queuedConnection(runtime,"session",pi,input);
  const original=mixed();
  const generate=()=>generationModels(runtime,new AbortController().signal,()=>{});
  expect((await generate()({primary:pi},input)).body).toBe("summary");
  expect(mixed()).not.toBe(original);
  await expect(generate()({primary:input},input)).rejects.toThrow("接続");
  const next=mixed();
  runtime.harnessRevisions={...runtime.harnessRevisions,Claude:++runtime.accountRevision};
  expect(mixed()).toBe(next);
  runtime.harnessRevisions={...runtime.harnessRevisions,Pi:++runtime.accountRevision};
  expect(mixed()).not.toBe(next);
});
