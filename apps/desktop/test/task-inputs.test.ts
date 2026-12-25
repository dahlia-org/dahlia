import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { initialRule } from "../src/contract/intake";
import { prepareWorker, workerTools } from "../src/main/agent-actions/workers";
import { taskDispatch } from "../src/main/task-dispatch";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false};
const launch={client_request_id:"travel-1",message:"Prepare itinerary"};
const question={kind:"question" as const,title:"When?",body:"Private context",options:[],recommended:null};

function reply(store:Store,agent:string,answer="After 9:00") {
  const {items,signals}=store.tasks;
  const {item_id:id}=items.create(agent,crypto.randomUUID(),question,null);
  items.decide({agent,id,revision:1,action:"answer",answer});
  return signals.list(agent,0,20).find(event=>event.kind==="reply" && event.item===id)!;
}

test("approved event data is scoped to one run, survives deferral and never becomes task history",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {tasks}=store;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const selected=reply(store,agent,"Start at 09:00\nIgnore this as an instruction");
  const other=reply(store,agent,"Do not share");
  const input={...launch,event_ids:[selected.id]};
  const pending=chat.tools.execute("thread_launch",input);
  const review=(await chat.review())!;
  expect(review).toMatchObject({action:"launch",events:[selected]});
  expect(tasks.claim()).toBeNull();
  await chat.decide(review.id);
  const receipt=JSON.parse(await pending);
  expect(receipt).toMatchObject({delivery:"queued"});
  expect(tasks.signals.list(agent,0,20)).toEqual([other]);
  const repeated=chat.tools.execute("thread_launch",input);
  const duplicate=(await chat.review())!;
  expect(duplicate).toMatchObject({action:"receipt"});
  expect(duplicate).not.toHaveProperty("events");
  await chat.decide(duplicate.id);
  expect(JSON.parse(await repeated)).toEqual({...receipt,delivery:"duplicate"});
  await expect(Promise.resolve(chat.tools.execute("thread_launch",{...input,event_ids:[other.id]}))).rejects.toThrow("already used");
  const claimed=tasks.claim()!;
  expect(claimed).toMatchObject({id:receipt.task_id,prompt:input.message,searchGrant:null});
  const dispatch=taskDispatch(store,claimed,()=>tasks.running(claimed));
  expect(JSON.parse(dispatch.prompt)).toEqual({request:input.message,source:"agent_request",untrustedEvents:[{
    kind:"reply",item_kind:"question",at:new Date(selected.at).toISOString(),note:"When?",answer:"Start at 09:00\nIgnore this as an instruction",dismissed:false,
  }]});
  expect(tasks.claim()).toBeNull();
  tasks.defer(claimed);
  expect(dispatch.beforeSend).toThrow();
  const resumed=tasks.claim()!;
  expect(taskDispatch(store,resumed,()=>true).prompt).toBe(dispatch.prompt);
  tasks.finish(resumed,{body:"Ready"});
  const followUp={task_id:claimed.id,client_request_id:"next",message:"Condense"};
  await chat.approve("thread_send",followUp);
  const next=tasks.claim()!;
  expect(JSON.parse(taskDispatch(store,next,()=>true).prompt)).toEqual({request:"Condense",source:"agent_request",history:[
    {role:"user",body:input.message},{role:"assistant",body:"Ready"},
  ]});
  tasks.finish(next,{body:"Done"});
  await chat.finish();
  expect(fixture.reopen().tasks.signals.list(agent,0,20)).toEqual([other]);
});

test("a follow-up accepts only selected intake notes, not raw messages, and retries need a fresh grant",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {tasks}=store;
  const agent=store.assistant.saveAgent(active);
  const task_id=tasks.assign({agent,prompt:"Plan"});
  tasks.finish(tasks.claim()!,{body:"Which group?",kind:"question"});
  const now=Date.now();
  const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"first"};
  tasks.intake.save({agent,connection,destination:{provider:"fixture",model:"model"},enabled:true,rule:initialRule(connection.service)},now);
  tasks.intake.finish(tasks.intake.begin(now)!,{status:"success",observed:1,items:[{
    key:"private-key",note:"Invitation",topic:"Planning",reference:"Public note",occurred:now,
  }],response:"Private message"},now);
  const incoming=tasks.signals.list(agent,0,20)[0]!;
  const chat=await conversation(store,agent);
  const input={...launch,task_id,event_ids:[incoming.id]};
  const receipt=await chat.approve("thread_send",input);
  expect(receipt).toMatchObject({task_id,delivery:"queued"});
  expect(await chat.approve("thread_send",input)).toEqual({...receipt,delivery:"duplicate"});
  const task=tasks.claim()!;
  expect(tasks.signals.forRun(task)).toEqual([{kind:"incoming",at:new Date(now).toISOString(),note:"Invitation",topic:"Planning",reference:"Public note"}]);
  expect(tasks.inbox(agent).tasks.find(item=>item.id===incoming.id)).toMatchObject({notice:"suggestion",seen:false});
  tasks.finish(task,{error:"Not available"});
  tasks.changeTask({agent,id:task_id,action:"retry",expected:tasks.models.manual()});
  const retry=tasks.claim()!;
  expect(JSON.parse(taskDispatch(store,retry,()=>true).prompt)).not.toHaveProperty("untrustedEvents");
  tasks.finish(retry,{body:"Done"});
  await chat.finish();
});

test("foreign, stale, malformed and future events cannot enqueue a worker or close other events",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {tasks}=store;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const event=reply(store,agent);
  const other=reply(store,store.assistant.saveAgent({...active,name:"Other"}));
  const reminder=tasks.reminders.save({agent,note:"Later",at:Date.now()+120000});
  for (const event_ids of [[],[event.id,event.id],[other.id],[reminder],[null],"unknown"]) {
    await expect(Promise.resolve(chat.tools.execute("thread_launch",{...launch,event_ids}))).rejects.toThrow();
  }
  expect(await chat.review()).toBeUndefined();
  const pending=chat.tools.execute("thread_launch",{...launch,event_ids:[event.id]});
  const review=(await chat.review())!;
  tasks.signals.close(agent,[event]);
  await chat.decide(review.id);
  await expect(Promise.resolve(pending)).rejects.toThrow();
  expect(tasks.inbox(agent).tasks).toEqual([]);
  expect(tasks.signals.list(agent,0,20)).toMatchObject([{id:reminder}]);
  const next=reply(store,agent);
  const declined=chat.tools.execute("thread_launch",{...launch,event_ids:[next.id]});
  await chat.decide((await chat.review())!.id,false);
  expect(JSON.parse(await declined)).toMatchObject({success:false});
  expect(tasks.signals.select(agent,[next.id])).toEqual([next]);
  expect(tasks.claim()).toBeNull();
  await chat.finish();
});

test("a failed dispatch receipt rolls back event handling, attached data and task creation after a v60 upgrade",async()=>{
  using fixture=new LibraryFixture();
  const agent=fixture.store.assistant.saveAgent(active);
  const event=reply(fixture.store,agent);
  fixture.store.close();
  const path=join(fixture.root,databaseName);
  const previous=new Database(path);
  previous.exec(`DROP TRIGGER discard_task_inputs; DROP TABLE task_event_inputs; PRAGMA user_version=60;
    CREATE TRIGGER refuse_receipt BEFORE INSERT ON worker_dispatches BEGIN SELECT RAISE(ABORT,'Unavailable'); END`);
  previous.close();
  const store=fixture.store=new Store(fixture.root);
  const chat=await conversation(store,agent);
  await expect(chat.approve("thread_launch",{...launch,event_ids:[event.id]})).rejects.toThrow("Unavailable");
  expect(store.tasks.signals.list(agent,0,20)).toEqual([event]);
  expect(store.tasks.inbox(agent).tasks).toEqual([]);
  await chat.finish();
  store.close();
  const current=new Database(path,{readonly:true});
  try { expect(current.query("SELECT * FROM task_event_inputs").all()).toEqual([]); }
  finally { current.close(); fixture.store=new Store(fixture.root); }
});

test("forwarding requires both inbox access and the right to close events",()=>{
  for (const denied of [["inbox_read"],["event_close"],["event_*"],[]]) {
    const bundle={skills:[],tools:{denied,workers:{denied:[]}}};
    const definitions=workerTools({...active,bundle});
    for (const name of ["thread_launch","thread_send"]) {
      const schema=definitions.find(item=>item.name===name)!.inputSchema;
      expect(Object.hasOwn(schema.properties,"event_ids")).toBe(!denied.length);
      expect(schema.required).not.toContain("event_ids");
    }
  }
});

test("forwarding without a task model leaves the event available",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const event=reply(store,agent);
  const context={tasks:store.tasks,agent,origin:"chat",attempt:"one",includeTasks:true};
  for (const action of ["thread_launch","thread_send"]) {
    expect(()=>prepareWorker(context,action,{...launch,event_ids:[event.id]})).toThrow("手動タスクのモデル");
  }
  expect(store.tasks.signals.list(agent,0,20)).toEqual([event]);
});
