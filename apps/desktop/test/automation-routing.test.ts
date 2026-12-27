import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { Automation } from "../src/main/automation";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false,dreaming:false};
const destination={provider:"custom",model:"scheduler",thinking:"high"} as const;
const timer={trigger:"interval",minutes:15,prompt:"Review progress",destination} as const;

test("a scheduled run reads Home and sends a single notice to a separate conversation without switching Home",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Other chat");
  const home=assistant.append(target,undefined,"user","Account plan");
  const route={runsIn:"home",resultsTo:{thread}} as const;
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
  expect(store.assistant.chatContext(target,thread).history.at(-1)).toMatchObject({agentTurn:"notice",body:"Updated plan"});
  expect(store.assistant.turns.currentThread(agent)).toBe(home);
  expect(store.tasks.counts().total).toBe(0);
  expect(notices).toBe(0);
});

test("routes reject foreign and task chats, cancel stale pending work, and fail closed before sharing history",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const other=assistant.saveAgent({...active,name:"Other"});
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Private");
  const route={runsIn:{thread},resultsTo:"none"} as const;
  expect(()=>tasks.schedule({...timer,agent:other,route})).toThrow();
  const id=tasks.schedule({...timer,agent,route});
  tasks.changeSchedule({agent,id,action:"run"});
  tasks.schedule({...timer,id,agent,route:{runsIn:"new",resultsTo:"none"}});
  expect(tasks.claim()).toBeNull();
  tasks.changeSchedule({agent,id,action:"run"});
  const task=tasks.claim()!;
  expect(tasks.finish(task,{body:"silent"})).toBe(false);
  const worker=tasks.inbox(agent).tasks.find(item=>item.id===task.id)!.thread!;
  expect(()=>tasks.schedule({...timer,agent,route:{runsIn:"new",resultsTo:{thread:worker}}})).toThrow();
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

test.each(["empty","existing","updated"] as const)("Home delivery excludes the task's own thread with %s Home",async state=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const target={scope:"agent",id:agent} as const;
  const home=state==="empty" ? undefined : assistant.append(target,undefined,"user","Plans");
  const id=tasks.schedule({...timer,agent,route:{runsIn:"new",resultsTo:"home"}});
  tasks.changeSchedule({agent,id,action:"run"});
  const run=new Automation(fixture.store,{complete:async request=>{
    request.beforeSend!();
    if (state==="updated") assistant.append(target,home,"user","An unrelated update");
    return "Daily brief";
  }},()=>"idle",()=>{},()=>{});
  await run.tick();
  const [task]=tasks.inbox(agent).tasks;
  expect(task).toMatchObject({status:"completed",seen:true});
  const current=assistant.turns.currentThread(agent);
  expect(current).toBeTruthy();
  if (home) expect(current).toBe(home);
  expect(current).not.toBe(task!.thread);
  expect(assistant.conversations(target,current).messages.at(-1)).toMatchObject({agentTurn:"notice",body:"Daily brief"});
  expect(assistant.conversations(target,task!.thread!).messages).toHaveLength(2);
});

test("the editor must confirm the current default, including an unset model, before saving",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Review",route:{runsIn:"home",resultsTo:"inbox"} as const};
  await api.schedule({...draft,expectedAutomatic:null});
  assistant.saveModels(agent,{unattended:{expected:null,choice:destination}});
  await expect(Promise.resolve(api.schedule({...draft,expectedAutomatic:null}))).rejects.toThrow();
  await expect(Promise.resolve(api.schedule(draft))).rejects.toThrow();
  await api.schedule({...draft,expectedAutomatic:destination});
  expect(tasks.inbox(agent).schedules).toHaveLength(2);
});

test("a stale schedule editor cannot restore revoked history by renaming a schedule",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const api=new Automation(fixture.store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const draft={agent,trigger:"daily" as const,minutes:540,prompt:"Check",route:{runsIn:"home",resultsTo:"inbox"} as const};
  const id=tasks.schedule(draft);
  const previous=tasks.findSchedule(agent,id);
  tasks.schedule({...draft,id,route:{runsIn:"new",resultsTo:"inbox"}});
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
  const draft={agent,trigger:"interval" as const,minutes:15,prompt:"Check",route:{runsIn:"new",resultsTo:"inbox"} as const};
  const id=tasks.schedule(draft,0);
  const previous=tasks.findSchedule(agent,id);
  tasks.dispatch(900000);
  const edit={...draft,id,previous,name:"Updated",expectedAutomatic:null};
  await api.schedule(edit);
  const updated=tasks.findSchedule(agent,id);
  expect(updated).toMatchObject({name:"Updated",due:1800000});
  tasks.changeSchedule({agent,id,action:"pause"});
  await expect(Promise.resolve(api.schedule({...edit,previous:updated}))).rejects.toThrow();
});
