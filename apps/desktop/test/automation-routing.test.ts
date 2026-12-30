import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { ChatApprovals } from "../src/main/chat-approval";
import { Automation } from "../src/main/automation";
import { assistantRequests } from "./fixtures/assistant";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { databaseName } from "../src/storage/store";

const active={...initial,paused:false,dreaming:false};
const destination={provider:"custom",model:"scheduler",thinking:"high"} as const;
const timer={trigger:"interval",minutes:15,prompt:"Review progress"} as const;

test("direct chat, scheduled actions and once-only reminders follow the same Home session boundary",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const sent:Completion[]=[];
  const complete=async(input:Completion)=>{sent.push(input);return "Reply";};
  const api=assistantRequests(store,complete);
  const agent=store.assistant.saveAgent({...active,unattended:{expected:null,choice:{provider:"fixture",model:"mock"}}});
  const target={scope:"agent",id:agent,operation:"chat"} as const;
  const thread=await api.generate({...target,prompt:"Earlier question"});
  const runner=new Automation(store,{complete},()=>"idle",()=>{},()=>{});
  const id=store.tasks.schedule({...timer,agent});
  store.tasks.changeSchedule({agent,id,action:"run"});
  await runner.tick();
  expect(sent[0]?.piSession).toEqual({id:thread,history:[]});
  expect(sent[1]?.system).toContain("Match the language of the current conversation");
  expect(sent[1]?.piSession).toMatchObject({id:thread,history:[{body:"Earlier question"},{body:"Reply"}]});
  await api.generate({...target,thread,prompt:"Start over",freshSession:true});
  const at=Date.now()+60000;
  store.tasks.reminders.save({agent,at,note:"Just once"});
  await runner.tick(at);
  await runner.tick(at);
  expect(sent).toHaveLength(4);
  expect(sent[2]?.piSession?.id).not.toBe(thread);
  expect(sent[3]?.piSession).toMatchObject({id:sent[2]?.piSession?.id,history:[{body:"Start over"},{body:"Reply"}]});
  expect(store.assistant.turns.currentThread(agent)).toBe(thread);
});

test("a scheduled run continues Home once without creating another chat",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Other chat");
  const home=assistant.append(target,undefined,"user","Account plan");
  const id=tasks.schedule({...timer,agent},0);
  const store=fixture.reopen();
  expect(store.tasks.findSchedule(agent,id)).toMatchObject({agent,prompt:timer.prompt});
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
  expect(sent[0]!.piSession).toMatchObject({id:home,history:[{body:"Account plan"}]});
  expect(sent[0]!.prompt).not.toContain("Account plan");
  expect(sent[0]!.prompt).not.toContain("Other chat");
  expect(store.assistant.chatContext(target,thread).history).toHaveLength(1);
  expect(store.assistant.chatContext(target,home).history.map(x=>x.body)).toEqual(["Account plan",timer.prompt,"Updated plan"]);
  expect(store.assistant.conversations(target,home).threads).toHaveLength(2);
  expect(store.assistant.turns.currentThread(agent)).toBe(home);
  const [task]=store.tasks.inbox(agent).tasks;
  expect(task).toMatchObject({thread:home,status:"completed",notice:"report",seen:false});
  expect(task!.resultPosition).toBeGreaterThan(0);
  for (let n=0;n<41;n++) store.assistant.append(target,home,"user","Later");
  expect(store.assistant.conversations(target,task!.thread!,task!.resultPosition!+1).messages.at(-1)).toMatchObject({body:"Updated plan"});
  expect(store.tasks.signals.list(agent,0,10)).toEqual([]);
  expect(notices).toBe(1);
  const workers=store.tasks.supervision;
  const search=async(query:string)=>(await workers.search(agent,query,null,new AbortController().signal)).items;
  expect(workers.snapshot(agent,task!.id).result).toBe("Updated plan");
  expect(await search("Updated plan")).toMatchObject([{id:task!.id,thread:null}]);
  expect(await search("Later")).toBeEmpty();
  store.assistant.update({...target,thread:home,archived:true});
  expect(()=>workers.snapshot(agent,task!.id)).toThrow("Task unavailable");
  expect(await search("Updated plan")).toBeEmpty();
  expect(await search(timer.prompt)).toBeEmpty();
  store.assistant.update({...target,thread:home,archived:false});
  expect(workers.snapshot(agent,task!.id).result).toBe("Updated plan");
});

test("queued follow-ups copy just the scheduled exchange into a manual worker",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {assistant,tasks,preferences}=store;
  preferences.save({...preferences.read(),taskProvider:"fixture",taskModel:"mock"});
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const target={scope:"agent",id:agent} as const;
  const home=assistant.append(target,undefined,"user","Private");
  tasks.schedule({...timer,agent},0);
  tasks.dispatch(900000);
  const pending=tasks.inbox(agent).tasks[0]!;
  tasks.followUps.add({agent,id:pending.id,revision:pending.revision,prompt:"Next",destination:tasks.models.manual()});
  const runner=new Automation(store,{complete:async()=>"Updated plan"},()=>"idle",()=>{},()=>{});
  await runner.tick(900000);
  expect(tasks.followUps.promote()).toBe(true);
  const next=tasks.inbox(agent).tasks[0]!;
  expect(next).toMatchObject({status:"pending",prompt:"Next"});
  expect(next.thread).not.toBe(home);
  expect(assistant.chatContext(target,next.thread!).history.map(row=>row.body)).toEqual([timer.prompt,"Updated plan"]);
  expect(assistant.turns.currentThread(agent)).toBe(home);
});

test("automatic Home consumes blank permissions without elevating access",()=>{
  for (const mode of ["ask","fullAccess"] as const) {
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const target={scope:"agent",id:store.assistant.saveAgent(active)} as const;
    const approvals=new ChatApprovals();
    approvals.change(store,{...target,thread:"",previous:"autoReview",mode});
    const {thread}=approvals.openHome(store.assistant,target.id);
    expect(approvals.state(store,target,thread).approval).toBe(mode==="ask" ? mode : "autoReview");
    expect(approvals.state(store,target,"").approval).toBe("autoReview");
  }
});

test("the first Home is visible to settings before an automated model call",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  store.tasks.schedule({...timer,agent},0);
  let published="",during="";
  const runner=new Automation(store,{complete:async()=>{
    during=published;
    return "Ready";
  }},()=>"idle",id=>{if (id===agent) published=store.assistant.turns.currentThread(id);},()=>{},()=>{});
  await runner.tick(900000);
  expect(during).toBeTruthy();
  expect(during).toBe(store.assistant.turns.currentThread(agent));
});

test("manual input during execution wins and a stale result cannot interrupt the user",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Private");
  const id=tasks.schedule({...timer,agent});
  tasks.changeSchedule({agent,id,action:"run"});
  const run=new Automation(fixture.store,{complete:async request=>{
    request.beforeSend!();
    assistant.acceptQuestion({...target,thread,prompt:"Manual question"},{manual:true});
    return "stale result";
  }},()=>"idle",()=>{},()=>{});
  await run.tick();
  expect(tasks.inbox(agent).tasks[0]?.status).toBe("failed");
  expect(assistant.turns.current(agent)?.blocked).toBe(1);
  expect(assistant.chatContext(target,thread).history.map(x=>x.body)).toEqual(["Private","Manual question"]);
});

test("old routes and model overrides cannot redirect a Bot run",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const target={scope:"agent",id:agent} as const;
  const other=assistant.append(target,undefined,"user","Private");
  const home=assistant.append(target,undefined,"user","Home");
  const id=tasks.schedule({...timer,agent});
  const legacy={modelOverride:{provider:"legacy",model:"other"},route:{runsIn:{thread:other}}};
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.run("UPDATE schedules SET automation=? WHERE id=?",[JSON.stringify(legacy),id]);
  db.close();
  const store=fixture.reopen();
  const sent:Completion[]=[];
  const run=new Automation(store,{complete:async request=>{sent.push(request);return "Daily brief";}},()=>"idle",()=>{},()=>{});
  await expect(Promise.resolve(run.requests().schedule({...timer,agent,...legacy,expectedAutomatic:destination}))).rejects.toThrow();
  store.tasks.changeSchedule({agent,id,action:"run"});
  await run.tick();
  expect(sent[0]).toMatchObject({...destination,piSession:{id:home,history:[{body:"Home"}]}});
  expect(store.assistant.chatContext(target,home).history.at(-1)?.body).toBe("Daily brief");
});

test("renaming an automation with an unset model holds queued work until the model returns",()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const id=tasks.schedule({...timer,agent});
  tasks.changeSchedule({id,agent,action:"run"});
  assistant.saveModels(agent,{unattended:{expected:destination,choice:null}});
  tasks.schedule({...timer,agent,id,name:"Renamed",expectedAutomatic:null,previous:tasks.findSchedule(agent,id)});
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({status:"pending",hold:"paused"});
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  tasks.schedule({...timer,agent,id,expectedAutomatic:destination,previous:tasks.findSchedule(agent,id)});
  tasks.changeSchedule({agent,id,action:"resume"});
  expect(tasks.claim()?.prompt).toBe(timer.prompt);
});

test("the editor must confirm the current default, including an unset model, before saving",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Review"};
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
  const override={...draft,id,previous,destination,expectedAutomatic:destination};
  await expect(Promise.resolve(api.schedule(override))).rejects.toThrow();
  await api.schedule({...draft,id,previous,expectedAutomatic:destination});
  expect(tasks.findSchedule(agent,id)).toMatchObject({enabled:false});
  tasks.changeSchedule({agent,id,action:"resume"});
  tasks.changeSchedule({agent,id,action:"run"});
  expect(tasks.models.resolve(tasks.claim()!)).toMatchObject(destination);
});

test("a timer firing during an edit does not invalidate consent, but a pause does",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"interval" as const,minutes:15,prompt:"Check"};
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

test("a Home schedule and its retries follow the Bot model and effort without pausing or reapproval",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const agent=assistant.saveAgent(active);
  assistant.append({scope:"agent",id:agent},undefined,"user","Private plan");
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const id=await api.schedule({agent,trigger:"interval",minutes:15,prompt:"Check",expectedAutomatic:destination});
  const updated={...destination,thinking:"low"} as const;
  assistant.saveModels(agent,{unattended:{expected:destination,choice:updated}});
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.run("UPDATE schedules SET automation=json_set('{}','$.destination',json(?)) WHERE id=?",[JSON.stringify(destination),id]);
  db.close();
  const store=fixture.reopen();
  const requests:Completion[]=[];
  const run=new Automation(store,{complete:async request=>{
    request.beforeSend!();
    requests.push(request);
    throw new Error("Temporary failure");
  }},()=>"idle",()=>{},()=>{});
  await run.tick(store.tasks.findSchedule(agent,id).due!);
  expect(requests).toHaveLength(1);
  expect(requests[0]).toMatchObject(updated);
  expect(requests[0]!.piSession?.history[0]?.body).toBe("Private plan");
  const failed=store.tasks.inbox(agent).tasks[0]!;
  expect(failed.retryDestination).toMatchObject(updated);
  const replacement={provider:"other",model:"replacement"};
  store.assistant.saveModels(agent,{unattended:{expected:updated,choice:replacement}});
  expect(store.tasks.findSchedule(agent,id)).toMatchObject({enabled:true});
  const retry=store.tasks.inbox(agent).tasks[0]!;
  expect(retry.retryDestination).toMatchObject(replacement);
  store.tasks.changeTask({agent,id:retry.id,action:"retry",expected:retry.retryDestination});
  await run.tick();
  await run.tick(store.tasks.findSchedule(agent,id).due!);
  expect(requests).toHaveLength(3);
  for (const request of requests.slice(1)) {
    expect(request).toMatchObject(replacement);
    expect(request.piSession?.history[0]?.body).toBe("Private plan");
  }
});

test("a confirmed retry cannot send later Home messages to the previous Bot model",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {assistant,tasks}=store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  tasks.schedule({...timer,agent},0);
  const requests:Completion[]=[];
  const runner=new Automation(store,{complete:async request=>{
    request.beforeSend!();
    requests.push(request);
    throw new Error("Offline");
  }},()=>"idle",()=>{},()=>{});
  await runner.tick(900000);
  const failed=tasks.inbox(agent).tasks[0]!;
  tasks.changeTask({id:failed.id,agent,action:"retry",expected:failed.retryDestination});
  const replacement={provider:"fixture",model:"mock"};
  assistant.saveModels(agent,{unattended:{expected:destination,choice:replacement}});
  assistant.append({scope:"agent",id:agent},assistant.turns.currentThread(agent),"user","Later message");
  await runner.tick(900000);
  expect(requests).toHaveLength(1);
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({status:"failed",retryDestination:replacement});
});

test("cron validates five fields, advances across restarts, coalesces missed occurrences and retimes edits",async()=>{
  using fixture=new LibraryFixture();
  const agent=fixture.store.assistant.saveAgent({...active,unattended:{expected:null,choice:destination}});
  const input={...timer,agent,trigger:"cron" as const,cron:"0 9 * * 1-5",minutes:0};
  const at=(day:number,hour:number,minute=0)=>new Date(2026,11,day,hour,minute).getTime();
  const start=at(25,9);
  const tasks=fixture.store.tasks;
  for (const cron of ["0 0 30 2 *","*/0 9 * * *","@daily","0 25 * * *","0 9 * * * *","0 9 * *"]) {
    expect(()=>tasks.schedule({...input,cron},start)).toThrow("cron");
  }
  const id=tasks.schedule(input,start);
  const reopened=fixture.reopen().tasks;
  expect(reopened.findSchedule(agent,id)).toMatchObject({cron:input.cron,due:at(28,9)});
  reopened.dispatch(at(28,8,59));
  expect(reopened.claim()).toBeNull();
  reopened.dispatch(at(28,9));
  const task=reopened.claim()!;
  expect(task.prompt).toBe(timer.prompt);
  reopened.finish(task,{body:"OK"});
  reopened.schedule({...input,id,cron:"*/15 9,10 * * MON-FRI"},at(28,9));
  expect(reopened.findSchedule(agent,id).due).toBe(at(28,9,15));
  reopened.dispatch(at(28,10,30));
  reopened.dispatch(at(28,10,30));
  expect(reopened.inbox(agent).tasks).toHaveLength(2);
  expect(reopened.findSchedule(agent,id).due).toBe(at(28,10,45));
});

test("recording signals can be saved and resumed without a Bot model",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  for (const trigger of ["meetingStarted","meetingEnded","meetingAfterTranscript"] as const) {
    const draft={agent,trigger,minutes:0,prompt:"Review",expectedAutomatic:null};
    const id=await api.schedule(draft);
    await api.schedule({...draft,id,previous:tasks.findSchedule(agent,id)});
    tasks.changeSchedule({agent,id,action:"pause"});
    tasks.changeSchedule({agent,id,action:"resume"});
    expect(tasks.findSchedule(agent,id)?.enabled).toBe(true);
  }
});
