import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { Automation } from "../src/main/automation";
import { GenerationSlots } from "../src/main/generation-slots";
import { ToolReviews } from "../src/main/tool-reviews";
import { WorkerWaits } from "../src/main/worker-waits";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false,dreaming:false};
const launch={client_request_id:"packing",message:"Packing list"};

test("a requested worker queued behind its parent ends the wait but still completes in the inbox",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const {task_id,run_id}=await chat.approve("thread_launch",launch);
  const signal=new AbortController().signal;
  const slots=new GenerationSlots();
  const gate=Promise.withResolvers<void>();
  const parents=Array.from({length:3},()=>slots.run(signal,{},()=>gate.promise));
  const runner=new Automation(store,{complete:(input,workerSignal)=>slots.run(workerSignal,input,async()=>{
    input.beforeSend!();
    return '{"kind":"report","body":"Done"}';
  })},()=>"idle",()=>{},()=>{},()=>waits.refresh());
  const waits=new WorkerWaits((...args)=>runner.runRequested(...args),(...args)=>runner.waitBlocked(...args));
  const reviews=new ToolReviews(signal,()=>{});
  const read=()=>store.tasks.supervision.run(agent,{id:task_id},run_id);
  const result=await waits.wait({origin:chat.thread,agent,signal,timeout:1000,reviews,read});
  expect(result).toMatchObject({reason:"deferred",item:{status:"running"}});
  expect(reviews.current).toBeUndefined();
  gate.resolve();
  await Promise.all(parents);
  await Bun.sleep(0);
  expect(read().status).toBe("completed");
  await chat.finish();
});

async function startWait(chat:Awaited<ReturnType<typeof conversation>>,args:object) {
  const result=chat.tools.execute("thread_wait",args);
  const review=(await chat.review())!;
  expect(review).toMatchObject({kind:"workers",action:"wait"});
  await chat.decide(review.id);
  await Bun.sleep(0);
  const current=(await chat.review())!;
  expect(current.kind).toBe("workerWait");
  return {result,stop:()=>chat.decide(current.id,false),id:current.id};
}

test("an approved wait starts only the exact dispatched run during a chat and shares no text",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const pending=store.tasks.assign({agent,prompt:"Unrelated"});
  const {task_id,run_id}=await chat.approve("thread_launch",launch);
  const other=store.assistant.append(chat.target,undefined,"user","Another chat");
  let blocked=true;
  const runner=new Automation(store,{complete:async input=>{
    input.beforeSend!();
    expect(JSON.parse(input.prompt).request).toBe(launch.message);
    return '{"kind":"question","body":"Private result"}';
  }},requested=>requested && !blocked ? "recording" : "busy",()=>{},()=>{},()=>chat.service.workerWaits.refresh());
  const {result}=await startWait(chat,{task_id,run_id,timeout_ms:60000});
  await runner.runRequested(chat.thread,agent,run_id);
  blocked=false;
  await runner.runRequested(other,agent,run_id);
  await runner.runRequested(chat.thread,agent,store.tasks.supervision.run(agent,{id:pending}).runId);
  expect(store.tasks.inbox(agent).tasks.every(task=>task.status==="pending")).toBeTrue();
  await runner.runRequested(chat.thread,agent,run_id);
  const receipt=JSON.parse(await result);
  expect(receipt).toMatchObject({task_id,run_id,status:"completed",notice:"question",timed_out:false,stopped:false});
  expect(JSON.stringify(receipt)).not.toContain("Private");
  expect(JSON.stringify(receipt)).not.toContain("Packing");
  expect(await chat.review()).toBeUndefined();
  expect(store.tasks.supervision.run(agent,{id:pending}).status).toBe("pending");
  expect(await chat.approve("thread_wait",{thread_id:receipt.thread_id})).toMatchObject({run_id,status:"completed"});
  expect(await chat.approve("thread_read",{task_id,run_id})).toMatchObject({run_id,result:"Private result"});
  expect(store.tasks.inbox(agent).tasks.find(task=>task.id===task_id)!.seen).toBeFalse();
  await chat.finish();
});

test("timeout and stop waiting never cancel the worker; expired controls cannot affect another wait",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=await conversation(store,store.assistant.saveAgent(active));
  const {task_id,run_id}=await chat.approve("thread_launch",launch);
  const task=store.tasks.claim()!;
  const timeout=await chat.approve("thread_wait",{task_id,timeout_ms:8});
  expect(timeout).toMatchObject({run_id,timed_out:true,stopped:false,status:"running"});
  expect(timeout.next).toContain("End this turn");
  const first=await startWait(chat,{task_id});
  await expect(Promise.resolve().then(()=>chat.decide(first.id,true))).rejects.toThrow();
  await first.stop();
  expect(JSON.parse(await first.result)).toMatchObject({run_id,timed_out:false,stopped:true});
  expect(store.tasks.running(task)).toBeTrue();
  const second=await startWait(chat,{task_id});
  await expect(Promise.resolve().then(first.stop)).rejects.toThrow();
  store.tasks.changeTask({...task,action:"cancel"});
  chat.service.workerWaits.refresh();
  expect(JSON.parse(await second.result)).toMatchObject({status:"cancelled",run_id});
  expect(store.tasks.finish(task,{body:"late"})).toBeFalse();
  await chat.finish();
});

test("run identity survives deferral and restart but not retry or follow-up, even with identical input",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const {task_id,run_id}=await chat.approve("thread_launch",launch);
  const task=store.tasks.claim()!;
  store.tasks.defer(task);
  expect(store.tasks.supervision.run(agent,{id:task_id}).runId).toBe(run_id);
  const {result}=await startWait(chat,{task_id});
  const resumed=store.tasks.claim()!;
  store.tasks.finish(resumed,{error:"unavailable"});
  store.tasks.changeTask({...resumed,action:"retry",expected:store.tasks.models.manual()});
  chat.service.workerWaits.refresh();
  await expect(Promise.resolve(result)).rejects.toThrow("unavailable");
  const retry=store.tasks.claim()!;
  store.tasks.finish(retry,{body:"second result"});
  const current=store.tasks.supervision.run(agent,{id:task_id});
  expect(current.runId).not.toBe(run_id);
  expect(await chat.approve("thread_launch",launch)).toMatchObject({delivery:"duplicate",run_id});
  await expect(Promise.resolve(chat.tools.execute("thread_read",{task_id,run_id}))).rejects.toThrow();
  const follow=await chat.approve("thread_send",{task_id,client_request_id:"follow",message:launch.message});
  expect(follow.run_id).not.toBe(current.runId);
  expect(store.tasks.supervision.claimRequested(chat.thread,agent,run_id)).toBeNull();
  await chat.finish();
  expect(fixture.reopen().tasks.supervision.run(agent,{id:task_id}).runId).toBe(follow.run_id);
});

test("invalid, foreign, archived and superseded targets fail before approval",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=await conversation(store,store.assistant.saveAgent(active));
  const task_id=store.tasks.assign({agent:chat.id,prompt:"Packing"});
  const foreign=store.tasks.assign({agent:store.assistant.saveAgent({...active,name:"Other"}),prompt:"Private"});
  for (const args of [{},{task_id,thread_id:chat.thread},{task_id:foreign},{thread_id:chat.thread},{task_id,run_id:foreign},
    ...[60001,0,1.5,-1,"25",null].map(timeout_ms=>({task_id,timeout_ms}))]) {
    await expect(Promise.resolve(chat.tools.execute("thread_wait",args))).rejects.toThrow();
    expect(await chat.review()).toBeUndefined();
  }
  store.tasks.finish(store.tasks.claim()!,{body:"Report"});
  const thread=store.tasks.supervision.run(chat.id,{id:task_id}).thread!;
  store.assistant.update({...chat.target,thread,archived:true});
  await expect(Promise.resolve(chat.tools.execute("thread_wait",{task_id}))).rejects.toThrow();
  await chat.finish();
});

test("stopping the parent or changing the connection releases a wait without touching its task",async()=>{
  for (const abort of [false,true]) {
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const chat=await conversation(store,store.assistant.saveAgent(active));
    const {task_id}=await chat.approve("thread_launch",launch);
    const {result}=await startWait(chat,{task_id});
    if (abort) chat.service.shutdown();
    else {
      store.tasks.models.observeConnection(()=>2);
      chat.service.workerWaits.refresh();
    }
    await expect(Promise.resolve(result)).rejects.toThrow();
    expect(await chat.review()).toBeUndefined();
    expect(store.tasks.supervision.run(chat.id,{id:task_id}).status).toBe("pending");
    await chat.finish();
  }
});

test("v57 records retain their history without authorizing a legacy receipt to launch a worker",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=await conversation(store,store.assistant.saveAgent(active));
  const {task_id}=await chat.approve("thread_launch",launch);
  await chat.finish();
  store.close();
  const old=new Database(join(fixture.root,databaseName));
  old.exec("ALTER TABLE tasks DROP COLUMN runNumber; ALTER TABLE worker_dispatches DROP COLUMN runId; PRAGMA user_version=57");
  old.close();
  const {supervision}=(fixture.store=new Store(fixture.root)).tasks;
  const [item]=supervision.links(chat.id,chat.thread);
  expect(item).toMatchObject({id:task_id,title:launch.message,status:"pending"});
  expect(supervision.claimRequested(chat.thread,chat.id,item!.runId)).toBeNull();
});
