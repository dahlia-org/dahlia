import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import type { Completion, Model } from "../src/contract/provider";
import { workerRouting } from "../src/main/agent-actions/routing";
import { Automation } from "../src/main/automation";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active = {...initial,paused:false,dreaming:false};
const defaults = {provider:"fixture",model:"mock"};
const choice = {provider:"chat",model:"current"};
const suggested = {provider:"chat",model:"analysis",thinking:"high"} as const;
const models = async ():Promise<Model[]>=>[defaults,choice,{...suggested,levels:["low","high"]},{provider:"other",model:"private-model"}];
const launch = {client_request_id:"one",message:"Check the totals"};
const routed = {...launch,model:"analysis",effort:"high"};

test("v54 agents opt in by default; invalid or stale edits cannot reset an opt-out",()=>{
  using fixture = new LibraryFixture();
  const id = fixture.store.assistant.saveAgent(active);
  fixture.store.close();
  const db = new Database(join(fixture.root,databaseName));
  db.exec(`ALTER TABLE agents DROP COLUMN smartRouting; ALTER TABLE task_models DROP COLUMN manualDefaultProvider;
    ALTER TABLE task_models DROP COLUMN manualDefaultModel; PRAGMA user_version=54`);
  db.close();
  const store = fixture.store = new Store(fixture.root);
  const agent = store.assistant.agent(id);
  expect(agent.smartRouting).toBe(true);
  store.assistant.saveAgent({...agent,smartRouting:false});
  expect(()=>store.assistant.saveAgent(agent)).toThrow();
  const edited = store.assistant.agent(id);
  expect(()=>store.assistant.saveAgent({...edited,smartRouting:1 as unknown as boolean})).toThrow();
  store.assistant.saveAgent({...edited,name:"Renamed",smartRouting:undefined});
  expect(fixture.reopen().assistant.agents()).toMatchObject([{name:"Renamed",smartRouting:false}]);
});

test("only the selected connection and supported efforts are proposed, reviewed and executed",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const {system,tools,review,decide,approve,finish} = await conversation(store,agent,{models,choice});
  expect(system).toContain("Smart routing is on");
  expect(system).toContain('"model":"analysis","efforts":["low","high"]');
  expect(system).not.toContain("private-model");
  expect(system).not.toContain('"model":"mock"');
  expect(JSON.stringify(tools.definitions)).not.toContain("private-model");
  for (const invalid of [{model:"mock"},{model:"private-model"},{model:42},{effort:"high"},{model:"analysis",effort:"medium"},
    {model:"analysis",effort:null},{model:"current",effort:"low"},{provider:"other"}]) {
    await expect(Promise.resolve(tools.execute("thread_launch",{...launch,...invalid}))).rejects.toThrow();
    expect(await review()).toBeUndefined();
  }
  const pending = tools.execute("thread_launch",routed);
  const proposal = (await review())!;
  expect(proposal).toMatchObject({kind:"workers",action:"launch",destination:suggested,suggested:true});
  expect(store.tasks.inbox(agent).tasks).toBeEmpty();
  await decide(proposal.id);
  const {task_id} = JSON.parse(await pending);
  expect(await approve("thread_launch",routed)).toMatchObject({delivery:"duplicate",task_id});
  await expect(approve("thread_launch",{...routed,effort:"low"})).rejects.toThrow("already used");
  expect(store.tasks.inbox(agent).tasks).toMatchObject([{id:task_id,executionModel:suggested,runMode:"manual",searchGrant:null}]);
  const sent:Completion[]=[];
  const service = new Automation(store,{complete:async input=>{input.beforeSend!();sent.push(input);return "Checked";}},()=>"idle",()=>{},()=>{});
  await service.tick();
  expect(sent[0]).toMatchObject({...suggested,background:false});
  expect(sent[0]!.system).not.toContain("Smart routing");
  expect(sent[0]!.tools).toBeUndefined();
  const followUp = {task_id,client_request_id:"next",message:"Check again"};
  await expect(Promise.resolve(tools.execute("thread_send",{...followUp,model:"analysis"}))).rejects.toThrow();
  await approve("thread_send",followUp);
  await service.tick();
  expect(sent[1]).toMatchObject(defaults);
  expect(sent[1]!.thinking).toBeUndefined();
  await finish();
});

test("smart routing offers only visible models on the current provider",async()=>{
  const available = await workerRouting(active,"chat",{models:async(refresh,provider)=>provider==="chat" && !refresh ? models() : []},{"chat/analysis":false});
  expect(available?.models.map(item=>item.model)).toEqual(["current"]);
  expect(available?.instructions).not.toContain('"analysis"');
  expect(await workerRouting(active,"chat",{models},{"chat/analysis":false,"chat/current":false})).toBeUndefined();
});

test("smart routing identifies visible Unity services across workspaces",async()=>{
  const choices=["one","two"].map(id=>({provider:"Pi",model:`unity-${id}`,name:"GPT Test",
    workspace:`${id}.cloud.databricks.com`,service:"system.ai.gpt-test"}));
  const routing=await workerRouting(active,"Pi",{models:async()=>choices});
  for (const choice of choices) {
    expect(routing?.instructions).toContain(choice.workspace);
    expect(routing?.instructions).toContain(choice.name);
    expect(routing?.instructions).toContain(choice.model);
  }
});

test("paused, restricted or opted-out agents do not load a catalog for routing",async()=>{
  let calls=0;
  const runtime={models:async()=>{calls++;return models();}};
  const bundle={skills:[],tools:{denied:["thread_*"],workers:{denied:[]}}};
  for (const restriction of [{paused:true},{smartRouting:false},{workerDenied:null},{bundle}]) {
    expect(await workerRouting({...active,...restriction},"chat",runtime)).toBeUndefined();
  }
  expect(calls).toBe(0);
});

for (const scenario of ["disabled","offline","empty"]) {
  test(`no routing prompt or model arguments when ${scenario}; ordinary delegation survives`,async()=>{
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const agent = store.assistant.saveAgent({...active,smartRouting:scenario!=="disabled"});
    const catalog = async()=>{if (scenario==="offline") throw new Error("Offline");return [choice];};
    const {system,tools,review,approve,finish} = await conversation(store,agent,{models:catalog});
    expect(system).not.toContain("Smart routing");
    await expect(Promise.resolve(tools.execute("thread_launch",routed))).rejects.toThrow();
    expect(await review()).toBeUndefined();
    await approve("thread_launch",launch);
    expect(store.tasks.inbox(agent).tasks[0]?.executionModel).toEqual(defaults);
    await finish();
  });
}

for (const change of ["review","default","account","beforeSend","restart"]) {
  test(`a routed task never silently changes destination after ${change}`,async()=>{
    using fixture = new LibraryFixture();
    let {store} = fixture;
    const agent = store.assistant.saveAgent(active);
    let revision=0;
    const sent:Completion[]=[];
    const runner=()=>new Automation(store,{
      get accountRevision(){return revision;},
      async complete(input) {
        if (change==="beforeSend" && !revision) revision++;
        input.beforeSend!();
        sent.push(input);
        return "Done";
      },
    },()=>"idle",()=>{},()=>{});
    let service=runner();
    const {tools,review,decide,finish} = await conversation(store,agent,{models,choice});
    const pending = tools.execute("thread_launch",routed);
    if (change==="review") revision++;
    await decide((await review())!.id);
    const result = JSON.parse(await pending);
    await finish();
    if (change==="review") {
      expect(result.success).toBe(false);
      expect(store.tasks.inbox(agent).tasks).toBeEmpty();
      return;
    }
    if (change==="default") store.preferences.save({...store.preferences.read(),taskModel:"new-default"});
    if (change==="account") revision++;
    if (change==="restart") {store=fixture.reopen();service=runner();}
    await service.tick();
    expect(sent).toBeEmpty();
    const task=(await service.requests().inbox({agent})).tasks[0]!;
    expect(task).toMatchObject({status:"failed",executionModel:suggested,error:expect.stringContaining("送信先")});
    await service.requests().changeTask({agent,id:task.id,revision:task.revision,action:"retry",expected:task.retryDestination});
    await service.tick();
    expect(sent[0]).toMatchObject({provider:"fixture",model:change==="default" ? "new-default" : "mock"});
    expect(sent[0]!.thinking).toBeUndefined();
  });
}
