import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { Automation } from "../src/main/automation";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { databaseName } from "../src/storage/store";

const active={...initial,paused:false,dreaming:false};
const destination={provider:"custom",model:"scheduler",thinking:"high"} as const;
const timer={trigger:"interval",minutes:15,prompt:"Review progress",destination} as const;

test("a scheduled run reads Home and keeps its result in the task without touching other chats",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Other chat");
  const home=assistant.append(target,undefined,"user","Account plan");
  const route={runsIn:"home"} as const;
  const id=tasks.schedule({...timer,agent,route},0);
  const store=fixture.reopen();
  expect(store.tasks.findSchedule(agent,id)).toMatchObject({route,destination});
  const sent:Completion[]=[];
  let notices=0;
  const run=new Automation(store,{complete:async request=>{
    request.beforeSend!();
    sent.push(request);
    return "Updated plan";
  }},()=>"idle",()=>{},()=>notices++);
  await run.tick(900000);
  expect(sent).toHaveLength(1);
  expect(sent[0]).toMatchObject({...destination,cwd:store.assistant.home(agent).path});
  expect(sent[0]!.system).toContain(initial.memory);
  expect(sent[0]!.prompt).toContain("Account plan");
  expect(sent[0]!.prompt).not.toContain("Other chat");
  expect(store.assistant.chatContext(target,thread).history).toHaveLength(1);
  expect(store.assistant.chatContext(target,home).history).toHaveLength(1);
  expect(store.assistant.turns.currentThread(agent)).toBe(home);
  const [task]=store.tasks.inbox(agent).tasks;
  expect(task).toMatchObject({status:"completed",notice:"report",seen:false});
  expect(store.assistant.conversations(target,task!.thread!).messages.at(-1)).toMatchObject({body:"Updated plan"});
  expect(store.tasks.signals.list(agent,0,10)).toEqual([]);
  expect(notices).toBe(1);
});

test("routes reject foreign and task chats, cancel stale pending work, and fail closed before sharing history",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const other=assistant.saveAgent({...active,name:"Other"});
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Private");
  const route={runsIn:{thread}} as const;
  expect(()=>tasks.schedule({...timer,agent:other,route})).toThrow();
  const id=tasks.schedule({...timer,agent,route});
  tasks.changeSchedule({agent,id,action:"run"});
  tasks.schedule({...timer,id,agent,route:{runsIn:"new"}});
  expect(tasks.claim()).toBeNull();
  tasks.changeSchedule({agent,id,action:"run"});
  const task=tasks.claim()!;
  expect(tasks.finish(task,{body:"done"})).toBe(true);
  const worker=tasks.inbox(agent).tasks.find(item=>item.id===task.id)!.thread!;
  expect(()=>tasks.schedule({...timer,agent,route:{runsIn:{thread:worker}}})).toThrow();
  tasks.schedule({...timer,id,agent,route});
  tasks.changeSchedule({agent,id,action:"run"});
  let sent=false;
  const run=new Automation(fixture.store,{complete:async request=>{
    assistant.append(target,thread,"user","Changed");
    request.beforeSend!();
    sent=true;
    return "unexpected";
  }},()=>"idle",()=>{},()=>{});
  await run.tick();
  expect(sent).toBe(false);
  const failed=tasks.inbox(agent).tasks[0]!;
  expect(failed.status).toBe("failed");
  expect(failed.retryContext).toMatchObject({route,threads:[{id:thread}]});
  expect(tasks.inbox().tasks.find(item=>item.id===failed.id)?.retryContext).toEqual(failed.retryContext);
});

test("a stored result destination from an earlier draft is ignored and the run stays an ordinary task",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const target={scope:"agent",id:agent} as const;
  const home=assistant.append(target,undefined,"user","Plans");
  const id=tasks.schedule({...timer,agent,route:{runsIn:"new"}});
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.run("UPDATE schedules SET automation=json_set(automation,'$.route.resultsTo','home') WHERE id=?",[id]);
  db.close();
  const store=fixture.reopen();
  expect(store.tasks.findSchedule(agent,id).route).toEqual({runsIn:"new"});
  store.tasks.changeSchedule({agent,id,action:"run"});
  const run=new Automation(store,{complete:async request=>{
    request.beforeSend!();
    return "Daily brief";
  }},()=>"idle",()=>{},()=>{});
  await run.tick();
  const [task]=store.tasks.inbox(agent).tasks;
  expect(task).toMatchObject({status:"completed",notice:"report",seen:false});
  expect(store.assistant.conversations(target,home).messages).toHaveLength(1);
  expect(store.assistant.conversations(target,task!.thread!).messages.at(-1)).toMatchObject({body:"Daily brief"});
});

test("the editor must confirm the current default, including an unset model, before saving",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Review",route:{runsIn:"home"} as const};
  const id=await api.schedule({...draft,expectedAutomatic:null});
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  expect(tasks.findSchedule(agent,id)).toMatchObject({enabled:false,needsModel:true});
  expect(()=>tasks.changeSchedule({agent,id,action:"resume"})).toThrow();
  expect(()=>tasks.changeSchedule({agent,id,action:"run"})).toThrow();
  await expect(Promise.resolve(api.schedule({...draft,expectedAutomatic:null}))).rejects.toThrow();
  await expect(Promise.resolve(api.schedule(draft))).rejects.toThrow();
  await api.schedule({...draft,expectedAutomatic:destination});
  expect(tasks.inbox(agent).schedules).toHaveLength(2);
  const previous=tasks.findSchedule(agent,id);
  await expect(Promise.resolve(api.schedule({...draft,id,previous,expectedAutomatic:destination}))).rejects.toThrow();
  tasks.schedule({...draft,id,destination});
  expect(tasks.findSchedule(agent,id)).toMatchObject({enabled:false,destination});
  tasks.changeSchedule({agent,id,action:"resume"});
  tasks.changeSchedule({agent,id,action:"run"});
  expect(tasks.models.resolve(tasks.claim()!)).toMatchObject(destination);
});

test("a stale schedule editor cannot restore revoked history by renaming a schedule",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Check",route:{runsIn:"home"} as const};
  const id=tasks.schedule(draft);
  const previous=tasks.findSchedule(agent,id);
  tasks.schedule({...draft,id,route:{runsIn:"new"}});
  await expect(Promise.resolve(api.schedule({...draft,id,name:"Renamed",previous,expectedAutomatic:null}))).rejects.toThrow();
  const current=tasks.findSchedule(agent,id);
  expect(current.route?.runsIn).toBe("new");
  await api.schedule({...current,name:"Renamed",previous:JSON.parse(JSON.stringify(current)),expectedAutomatic:null});
  expect(tasks.findSchedule(agent,id).name).toBe("Renamed");
});

test("a timer firing during an edit does not invalidate consent, but a pause does",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"interval" as const,minutes:15,prompt:"Check",route:{runsIn:"new"} as const};
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  const id=tasks.schedule({...draft,expectedAutomatic:destination},0);
  const previous=tasks.findSchedule(agent,id);
  tasks.dispatch(900000);
  const edit={...draft,id,previous,name:"Updated",expectedAutomatic:destination};
  await api.schedule(edit);
  const updated=tasks.findSchedule(agent,id);
  expect(updated).toMatchObject({name:"Updated",due:1800000});
  tasks.changeSchedule({agent,id,action:"pause"});
  await expect(Promise.resolve(api.schedule({...edit,previous:updated}))).rejects.toThrow();
});

test("a Home schedule and its retry keep the approved default after a model change",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const agent=assistant.saveAgent(active);
  assistant.append({scope:"agent",id:agent},undefined,"user","Private plan");
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const id=await api.schedule({agent,trigger:"interval",minutes:15,prompt:"Check",expectedAutomatic:destination,
    route:{runsIn:"home"}});
  assistant.saveModels(agent,{unattended:{expected:destination,choice:{provider:"other",model:"replacement"}}});
  const store=fixture.reopen();
  const requests:Completion[]=[];
  const run=new Automation(store,{complete:async request=>{
    request.beforeSend!();
    requests.push(request);
    throw new Error("Temporary failure");
  }},()=>"idle",()=>{},()=>{});
  await run.tick(store.tasks.findSchedule(agent,id).due!);
  expect(requests).toHaveLength(1);
  expect(requests[0]).toMatchObject(destination);
  expect(requests[0]!.prompt).toContain("Private plan");
  const failed=store.tasks.inbox(agent).tasks[0]!;
  expect(failed.retryDestination).toMatchObject(destination);
  store.tasks.changeTask({agent,id:failed.id,action:"retry",expected:failed.retryDestination});
  await run.tick();
  expect(requests).toHaveLength(2);
  expect(requests[1]).toMatchObject(destination);
});
