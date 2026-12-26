import { expect, test } from "bun:test";
import type { Completion, Model, ModelChoice } from "../src/contract/provider";
import { unattendedModelMissing } from "../src/contract/agent-model";
import { Automation } from "../src/main/automation";
import { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { assistantService, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const active = {...initial,paused:false,dreaming:false};
const choice = {provider:"other",model:"automatic",thinking:"high"} as const;
const defaults = {provider:"fixture",model:"mock"};
const catalog:Model[] = [defaults,{...choice,levels:["low","high"]}];
const timer = {trigger:"interval",minutes:15,prompt:"Check in"} as const;
const due = 15*60_000;

function settings(store:Store) {
  const {service,provider} = assistantService(store,async()=>"Done");
  provider.models = async()=>catalog;
  return {api:service.requests(()=>{}),provider};
}

function runner(store:Store,send:(input:Completion)=>string) {
  return new Automation(store,{complete:async input=>send(input)},()=>"idle",()=>{},()=>{});
}

for (const change of ["model","connection","beforeSend","restart"] as const) {
  test(`manual work retains its destination and requires confirmation after ${change}`,async()=>{
    using fixture=new LibraryFixture();
    let {store}=fixture;
    configureModel(store);
    const agent=store.assistant.saveAgent(active);
    let revision=0,blocked=true;
    const sent:Completion[]=[];
    const launch=()=>new Automation(store,{
      get accountRevision(){return revision;},
      async complete(input) {
        if (change==="beforeSend" && !sent.length && revision===0) revision++;
        input.beforeSend!();
        sent.push(input);
        return "Done";
      },
    },()=>blocked ? "busy" : "idle",()=>{},()=>{});
    let service=launch();
    const id=await service.requests().assignTask({agent,prompt:"Research",meetingTools:["query_meetings"]});
    await service.tick();
    expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({id,executionModel:defaults,status:"pending"});
    if (change==="connection") revision++;
    if (change==="model") store.preferences.save({...store.preferences.read(),taskModel:"next"});
    if (change==="restart") {
      store=fixture.reopen();
      service=launch();
    }
    blocked=false;
    await service.tick();
    await service.tick();
    expect(sent).toBeEmpty();
    const api=service.requests();
    const task=(await api.inbox({agent})).tasks[0]!;
    expect(task).toMatchObject({status:"failed",executionModel:defaults,error:expect.stringContaining("送信先")});
    const retry={agent,id,revision:task.revision,action:"retry" as const};
    expect(()=>api.changeTask(retry)).toThrow("送信先");
    revision++;
    expect(()=>api.changeTask({...retry,expected:task.retryDestination})).toThrow("送信先");
    const current=(await api.inbox({agent})).tasks[0]!;
    expect(current.status).toBe("failed");
    await api.changeTask({...retry,expected:current.retryDestination});
    await service.tick();
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({model:change==="model" ? "next" : "mock",provider:"fixture",background:false});
    expect(sent[0]?.tools).toBeUndefined();
  });
}

test("reopening preserves the task destination without inventing a default for intake",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const id=store.assistant.saveAgent({...active,unattended:{expected:null,choice}});
  const reopened=fixture.reopen();
  expect(reopened.preferences.agentModels(id)).toEqual({unattended:choice,intake:null,defaultModel:defaults});
  reopened.assistant.saveModels(id,{intake:{expected:null,choice:defaults}});
  expect(fixture.reopen().preferences.agentModels(id)).toMatchObject({unattended:choice,intake:defaults});
});

test("task and intake defaults save together, roll back on conflict and reset independently offline",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {api,provider}=settings(store);
  const id=await api.saveAgent(active);
  let calls=0;
  provider.models=async()=>{calls++;return catalog;};
  const unattended={expected:null,choice};
  const reader={...choice,thinking:"low"} as const;
  await api.saveAgentModels({id,unattended,intake:{expected:null,choice:reader}});
  expect(calls).toBe(1);
  const reset={expected:choice,choice:null};
  await expect(api.saveAgentModels({id,unattended:reset,intake:{expected:null,choice:defaults}})).rejects.toThrow("取り込み");
  await expect(api.saveAgentModels({id,unattended:reset,intake:{expected:reader,choice:{...reader,thinking:"max"}}})).rejects.toThrow("推論");
  expect(await api.agentModels({id})).toMatchObject({unattended:choice,intake:reader});
  provider.models=async()=>{throw new Error("offline");};
  await api.saveAgentModels({id,intake:{expected:reader,choice:null}});
  expect(store.assistant.agent(id).revision).toBe(1);
  expect(fixture.reopen().preferences.agentModels(id)).toMatchObject({unattended:choice,intake:null});
});

test("the editor validates the current catalog and saves agent, schedules and model atomically",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {api,provider} = settings(store);
  expect(await api.agentModels({})).toEqual({unattended:null,intake:null,defaultModel:defaults});
  const unattended = {expected:null,choice};
  await expect(api.saveAgent({...active,unattended:{expected:null,choice:{...choice,thinking:"max"}}})).rejects.toThrow("推論");
  await expect(api.saveAgent({...active,unattended,initialSchedules:[{...timer,minutes:0}]})).rejects.toThrow();
  expect(store.assistant.agents()).toEqual([]);
  const id = await api.saveAgent({...active,unattended,initialSchedules:[timer]});
  expect(store.tasks.inbox(id).schedules).toHaveLength(1);
  const snapshot = store.assistant.agent(id);
  const waiting = Promise.withResolvers<Model[]>();
  provider.models = ()=>waiting.promise;
  const pending = api.saveAgent({...snapshot,name:"Changed",unattended:{expected:choice,choice:defaults}});
  const changed = {...choice,thinking:"low"} as const;
  store.assistant.saveModels(id,{unattended:{expected:choice,choice:changed}});
  waiting.resolve(catalog);
  await expect(pending).rejects.toThrow("変更");
  expect(store.assistant.agent(id)).toEqual(snapshot);
  expect((await api.agentModels({id})).unattended).toEqual(changed);
  provider.models = async()=>{throw new Error("offline");};
  await expect(api.saveAgentModels({id,unattended:{expected:changed,choice}})).rejects.toThrow("offline");
  await api.saveAgentModels({id,unattended:{expected:changed,choice:null}});
  expect(store.assistant.agent(id).revision).toBe(snapshot.revision);
  expect(fixture.reopen().preferences.agentModels(id)).toEqual({unattended:null,intake:null,defaultModel:defaults});
});

test("a scheduled task keeps its destination across restart, while manual replies and assignments use their own model",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {api} = settings(store);
  const agent = await api.saveAgent({...active,unattended:{expected:null,choice}});
  store.assistant.saveAgent({...active,name:agent});
  expect(store.preferences.agentPreference(agent)).toBeUndefined();
  store.tasks.schedule({...timer,agent},0);
  expect(store.tasks.dispatch(due)).toBe(1);
  await api.saveAgentModels({id:agent,unattended:{expected:choice,choice:null}});
  const reopened = fixture.reopen();
  expect(reopened.tasks.inbox(undefined,"active").tasks[0]?.executionModel).toEqual(choice);
  const sent:Completion[] = [];
  const service = runner(reopened,input=>{
    sent.push(input);
    return sent.length===1 ? JSON.stringify({kind:"question",body:"When?"}) : "Done";
  });
  await service.tick(due);
  expect(sent[0]).toMatchObject(choice);
  expect(sent[0]?.tools).toBeUndefined();
  expect(sent[0]?.external).toBeUndefined();
  const {id,revision} = reopened.tasks.inbox(agent).tasks[0]!;
  expect(reopened.tasks.inbox(agent,"unread").tasks[0]?.executionModel).toEqual(choice);
  reopened.assistant.saveModels(agent,{unattended:{expected:null,choice}});
  reopened.preferences.save({...reopened.preferences.read(),model:"another-chat"});
  reopened.tasks.reply({id,revision,agent,action:"answer",prompt:"Tomorrow"});
  expect(reopened.tasks.inbox(agent).tasks[0]).toMatchObject({executionModel:defaults,origin:"automatic",runMode:"manual"});
  await service.tick(due);
  reopened.tasks.assign({agent,prompt:"Manual"});
  await service.tick(due);
  expect(sent).toHaveLength(3);
  for (const input of sent.slice(1)) {
    expect(input).toMatchObject(defaults);
    expect(input.thinking).toBeUndefined();
  }
});

test("Inbox preserves automatic questions and suggestions until a manual model is selected",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  store.preferences.save({...store.preferences.read(),...defaults});
  const agent=store.assistant.saveAgent({...active,unattended:{expected:null,choice}});
  const api=runner(store,()=>"Done").requests();
  expect(()=>api.assignTask({agent,prompt:"Manual"})).toThrow("手動タスクのモデル");
  expect(store.tasks.inbox(agent).tasks).toHaveLength(0);
  for (const kind of ["question","suggestion","report"] as const) {
    store.tasks.reminders.save({agent,at:due,note:kind},0);
    store.tasks.dispatch(due);
    const task=store.tasks.claim()!;
    store.tasks.finish(task,{kind,body:kind});
    const before=store.tasks.inbox(agent).tasks.find(item=>item.id===task.id)!;
    const target={agent,id:task.id,revision:before.revision};
    const input=kind==="suggestion" ? {...target,action:"accept" as const} :
      {...target,action:kind==="question" ? "answer" as const : "followUp" as const,prompt:"Tomorrow"};
    expect(()=>api.replyTask(input)).toThrow("手動タスクのモデル");
    expect(store.tasks.inbox(agent).tasks.find(item=>item.id===task.id)).toEqual(before);
    if (kind==="suggestion") api.replyTask({...target,action:"dismiss"});
  }
  const id=store.tasks.delegate(agent,"Explicit",choice);
  expect(store.tasks.inbox(agent).tasks.find(item=>item.id===id)?.executionModel).toMatchObject(choice);
});

test("automatic tasks never use the chat default, and explicit retry picks up the newly selected model",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  configureModel(store);
  const agent = store.assistant.saveAgent(active);
  const at = Date.now()+60_000;
  store.tasks.reminders.save({agent,at,note:"Follow up"});
  expect(store.tasks.dispatch(at)).toBe(1);
  const sent:ModelChoice[] = [];
  const service = runner(store,input=>{sent.push(input);return "Done";});
  await service.tick(at);
  expect(sent).toBeEmpty();
  const task = store.tasks.inbox(agent).tasks[0]!;
  expect(task.status).toBe("failed");
  expect(task.error).toContain(unattendedModelMissing);
  expect(task.executionModel).toBeNull();
  store.assistant.saveModels(agent,{unattended:{expected:null,choice}});
  const retry={id:task.id,agent,action:"retry" as const,revision:task.revision};
  expect(()=>store.tasks.changeTask({...retry,expected:task.retryDestination})).toThrow("送信先");
  const expected=store.tasks.inbox(agent).tasks[0]!.retryDestination;
  expect(expected).toMatchObject(choice);
  store.tasks.changeTask({...retry,expected});
  store.tasks.models.observeConnection(()=>1);
  expect(()=>store.tasks.models.resolve(task)).toThrow("送信先");
  store.tasks.models.observeConnection(()=>0);
  store.assistant.saveModels(agent,{unattended:{expected:choice,choice:null}});
  expect(store.tasks.inbox(agent).tasks[0]?.executionModel).toEqual(choice);
  await service.tick(at);
  expect(sent).toMatchObject([choice]);
});

test("meeting preparations keep the automatic model selected at dispatch across restart",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  configureModel(store);
  const agent = store.assistant.saveAgent({...active,unattended:{expected:null,choice}});
  store.tasks.schedule({...timer,trigger:"preparation",agent},due);
  expect(store.tasks.preparations.dispatch([{event:"next",start:due+1000,series:"series"}],due)).toBe(1);
  store.assistant.saveModels(agent,{unattended:{expected:choice,choice:defaults}});
  const {tasks}=fixture.reopen();
  const preparation = tasks.inbox(agent).tasks[0]!;
  expect(preparation.executionModel).toEqual(choice);
  expect(tasks.models.resolve(preparation)).toEqual(choice);
});
