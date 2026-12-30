import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { initialRule } from "../src/contract/intake";
import { inboxTools, prepareInbox } from "../src/main/agent-actions/inbox";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const question={kind:"question" as const,title:"Which train?",body:"Two departures",options:["08:00","09:00"],recommended:1};
const report={kind:"report" as const,title:"Trip notes",body:"Confirmed",options:[],recommended:null};
const suggestion={...report,kind:"suggestion" as const,title:"Take a break"};
const active={...initial,paused:false};

test("an approved question is an independent item, not a task, and an answer is delivered only once",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {id:agent,approve,tools,review,decide,finish}=await conversation(store);
  const {tasks}=store;
  const pending=tools.execute("item_create",question);
  const proposal=(await review())!;
  expect(proposal).toMatchObject({kind:"inbox",action:"create",draft:question});
  expect(tasks.counts().total).toBe(0);
  await decide(proposal.id);
  const {item_id:id}=JSON.parse(await pending);
  expect(await approve("item_create",question)).toMatchObject({duplicate:true,item_id:id});
  expect(tasks.counts()).toEqual({total:1,byAgent:{[agent]:1}});
  expect(tasks.inbox(agent).tasks).toEqual([]);
  expect(tasks.items.list({resolved:false}).items).toMatchObject([{...question,id,status:"open",revision:1}]);
  const page=await approve("inbox_read",{});
  expect(page.items).toMatchObject([{item_id:id,title:question.title}]);
  expect(JSON.stringify(page)).not.toContain(question.body);
  expect(tasks.counts().total).toBe(1);
  const other=store.assistant.saveAgent({...initial,name:"Other"});
  const decision={agent,id,revision:1,action:"answer" as const,answer:" 09:00\n🚅 "};
  expect(()=>tasks.items.decide({...decision,agent:other})).toThrow();
  expect(()=>tasks.items.decide({...decision,revision:0})).toThrow();
  expect(()=>tasks.items.decide({...decision,answer:"  "})).toThrow();
  expect(()=>tasks.items.decide({...decision,answer:"🛤".repeat(4001)})).toThrow();
  expect(()=>tasks.items.decide({...decision,action:"accept"})).toThrow();
  tasks.items.decide(decision);
  expect(()=>tasks.items.decide(decision)).toThrow();
  expect(tasks.counts().total).toBe(0);
  expect(tasks.events({agent,filter:"replies"}).events).toMatchObject([{kind:"reply",title:question.title,handled:null}]);
  expect(tasks.signals.list(other,0,20)).toEqual([]);
  const approved=await approve("inbox_read",{});
  expect(approved).toMatchObject({items:[],tasks:[],events:[{kind:"reply",item_id:id,item_kind:"question",note:question.title,answer:"09:00\n🚅",dismissed:false}]});
  const event=approved.events[0].event_id;
  expect(()=>tasks.signals.select(other,[event])).toThrow();
  expect(await approve("event_close",{event_ids:[event]})).toMatchObject({closed:[event]});
  expect(tasks.signals.list(agent,0,20)).toEqual([]);
  await finish();
  const reopened=fixture.reopen();
  expect(reopened.tasks.events({agent}).events[0]?.handled).toBeNumber();
  expect(reopened.tasks.items.list({resolved:true}).items).toMatchObject([{id,status:"done",answer:"09:00\n🚅",revision:2}]);
  expect(reopened.tasks.signals.list(agent,0,20)).toEqual([]);
});

test("only answers, dismissed questions and accepted suggestions signal the agent; dismissed suggestions stay quiet for 30 days",()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent(initial);
  const now=Date.now();
  const create=(draft:typeof report|typeof question|typeof suggestion)=>({agent,revision:1,id:tasks.items.create(agent,crypto.randomUUID(),draft,null,now).item_id});
  const target=create(report);
  expect(()=>tasks.items.decide({...target,action:"dismiss"})).toThrow();
  tasks.items.decide({...target,action:"acknowledge"},now);
  tasks.items.decide({...create(suggestion),action:"dismiss"},now);
  expect(tasks.signals.list(agent,0,20)).toEqual([]);
  expect(()=>tasks.items.create(agent,"repeat",suggestion,null,now+30*86400000)).toThrow();
  const accepted=tasks.items.create(agent,"later",suggestion,null,now+30*86400000+1);
  tasks.items.decide({...target,id:accepted.item_id,action:"accept"},now+30*86400000+2);
  tasks.items.decide({...create(question),action:"dismiss"},now+1);
  tasks.items.decide({...create(question),action:"answer",answer:"accepted"},now+2);
  expect(tasks.signals.list(agent,0,20)).toMatchObject([{note:question.title,itemKind:"question",answer:null},
    {note:question.title,itemKind:"question",answer:"accepted"},{note:suggestion.title,itemKind:"suggestion",answer:"accepted"}]);
  expect(tasks.items.list({agent,resolved:true}).items).toHaveLength(5);
  expect(tasks.claim()).toBeNull();
});

test("invalid items, foreign task links and declined changes do not add notifications",async()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const other=assistant.saveAgent({...active,name:"Other"});
  tasks.assign({agent:other,prompt:"Foreign"});
  tasks.finish(tasks.claim()!,{body:"Not for this agent"});
  const thread_id=tasks.inbox(other).tasks[0]!.thread;
  const chat=await conversation(fixture.store);
  for (const changes of [{thread_id},{title:"line\nbreak"},{options:["x"," x "]},{options:Array(6).fill("x")},{kind:"other"},
    {recommended:2},{body:"x".repeat(4001)},{options:[true]},{meeting_event_id:"unknown"}]) {
    await expect(Promise.resolve(chat.tools.execute("item_create",{...question,...changes}))).rejects.toThrow();
    expect(await chat.review()).toBeUndefined();
  }
  const pending=chat.tools.execute("item_create",question);
  await chat.decide((await chat.review())!.id,false);
  expect(JSON.parse(await pending).success).toBe(false);
  expect(tasks.items.list({resolved:false}).items).toEqual([]);
  expect(tasks.signals.list(chat.id,0,20)).toEqual([]);
  await chat.finish();
});

test("linked task titles are rechecked after approval and inbox replies never overwrite worker results",async()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent(active);
  const task=tasks.assign({agent,prompt:"Find trains"});
  tasks.finish(tasks.claim()!,{body:"Private result"});
  const thread_id=tasks.inbox(agent).tasks[0]!.thread!;
  const chat=await conversation(fixture.store,agent);
  const request=chat.tools.execute("item_create",{...question,thread_id});
  const review=(await chat.review())!;
  expect(review).toMatchObject({related:{id:task,thread:thread_id}});
  assistant.update({scope:"agent",id:agent,thread:thread_id,title:"New name"});
  await chat.decide(review.id);
  await expect(Promise.resolve(request)).rejects.toThrow();
  const {item_id:id}=await chat.approve("item_create",{...question,thread_id});
  const read=chat.tools.execute("inbox_read",{});
  const snapshot=(await chat.review())!;
  expect(snapshot).toMatchObject({page:{tasks:[{title:"New name"}],items:[{title:question.title,thread:thread_id}]}});
  expect(JSON.stringify(snapshot)).not.toContain("Private result");
  tasks.items.decide({agent,id,revision:1,action:"answer",answer:"Later"});
  await chat.decide(snapshot.id);
  await expect(Promise.resolve(read)).rejects.toThrow();
  expect((await chat.approve("inbox_read",{})).events).toMatchObject([{task_id:task,thread_id,answer:"Later"}]);
  expect(tasks.inbox(agent).tasks).toMatchObject([{id:task,status:"completed",seen:false,preview:"Private result"}]);
  await chat.finish();
});

test("an inbox without thread listing does not reveal or accept task links",()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent(active);
  const task=tasks.assign({agent,prompt:"Find trains"});
  tasks.finish(tasks.claim()!,{body:"Private result"});
  const thread=tasks.inbox(agent).tasks[0]!.thread!;
  const {item_id:id}=tasks.items.create(agent,"first",question,task);
  const read=()=>prepareInbox(tasks,agent,"restricted",false,"inbox_read",{}).apply();
  expect(inboxTools(false).find(tool=>tool.name==="item_create")?.inputSchema.properties).not.toHaveProperty("thread_id");
  expect(()=>prepareInbox(tasks,agent,"restricted",false,"item_create",{...question,thread_id:thread})).toThrow();
  expect(read()).toMatchObject({tasks:[],items:[{item_id:id}]});
  expect(JSON.stringify(read())).not.toContain(task);
  tasks.items.decide({agent,id,revision:1,action:"answer",answer:"Later"});
  const answered=read();
  expect(answered).toMatchObject({tasks:[],events:[{kind:"reply",answer:"Later"}]});
  expect(JSON.stringify(answered)).not.toContain(thread);
  expect(JSON.stringify(answered)).not.toContain(task);
});

test("incoming events expose just the selected note; mixed closing is atomic and cannot decide a user suggestion",async()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent(active);
  const now=Date.now();
  const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"first"};
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:"fixture",intakeModel:"model"});
  tasks.intake.save({agent,connection,enabled:true,rule:initialRule(connection.service)},now);
  const attempt=tasks.intake.begin(now)!;
  tasks.intake.finish(attempt,{status:"success",observed:2,items:[{key:"1",note:"Check date",topic:"Trip",occurred:now-10}],response:"Private raw content"},now);
  const reminder=tasks.reminders.save({agent,note:"Later",at:now+50000},now);
  const chat=await conversation(fixture.store,agent);
  const result=await chat.approve("inbox_read",{});
  expect(result.events).toMatchObject([{kind:"incoming",note:"Check date",topic:"Trip"},{event_id:reminder,note:"Later"}]);
  expect(JSON.stringify(result)).not.toContain("Private raw content");
  const incoming=result.events[0].event_id;
  expect(tasks.signals.list(agent,0,1,false)).toMatchObject([{id:reminder}]);
  expect(()=>prepareInbox(tasks,agent,"restricted",false,"event_close",{event_ids:[incoming]})).toThrow();
  const event_ids=[incoming,reminder];
  const pending=chat.tools.execute("event_close",{event_ids});
  const review=(await chat.review())!;
  expect(review).toMatchObject({action:"close",events:[{id:incoming},{id:reminder}]});
  tasks.reminders.cancel(agent,[reminder]);
  await chat.decide(review.id);
  await expect(Promise.resolve(pending)).rejects.toThrow();
  expect(tasks.signals.list(agent,0,20)).toHaveLength(1);
  expect(await chat.approve("event_close",{event_ids:[incoming]})).toMatchObject({closed:[incoming]});
  expect(tasks.signals.list(agent,0,20)).toEqual([]);
  expect(tasks.inbox(agent).tasks).toMatchObject([{id:incoming,seen:false,notice:"suggestion"}]);
  expect(tasks.events({agent}).events[0]?.handled).toBeNumber();
  await chat.finish();
});

test("equal timestamps page without duplicates; failed signal persistence leaves the item open",()=>{
  using fixture=new LibraryFixture();
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent(initial);
  const other=assistant.saveAgent({...initial,name:"Other"});
  const now=Date.now();
  for (let index=0;index<63;index++) tasks.items.create(agent,String(index),question,null,now);
  const first=tasks.items.list({agent,resolved:false});
  const second=tasks.items.list({agent,resolved:false,before:first.next});
  const last=tasks.items.list({agent,resolved:false,before:second.next});
  expect(first.items).toHaveLength(30);
  expect(last.next).toBeUndefined();
  expect(new Set([...first.items,...second.items,...last.items].map(item=>item.id)).size).toBe(63);
  expect(tasks.items.list({agent:other,resolved:false,before:first.next}).items).toEqual([]);
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  try { db.exec("CREATE TRIGGER refuse_answer BEFORE INSERT ON agent_events BEGIN SELECT RAISE(ABORT,'Unavailable'); END"); }
  finally { db.close(); }
  fixture.store=new Store(fixture.root);
  expect(()=>fixture.store.tasks.items.decide({id:first.items[0]!.id,agent,revision:1,action:"dismiss"})).toThrow();
  expect(fixture.store.tasks.counts().total).toBe(63);
  expect(fixture.store.tasks.items.list({resolved:true}).items).toEqual([]);
});
