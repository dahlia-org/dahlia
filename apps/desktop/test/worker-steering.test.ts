import { expect, test } from "bun:test";
import type { Steer } from "../src/contract/provider";
import { Automation } from "../src/main/automation";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const launch={client_request_id:"first",message:"Draft"};
const send=(task_id:string,mode?:string)=>({task_id,message:"Shorter",client_request_id:"follow",...mode && {mode}});

async function scenario({store}:LibraryFixture,submit:Steer,manual=false) {
  const reply=Promise.withResolvers<string>();
  const runner=new Automation(store,{complete:async(input,signal,delta,register)=>{
    input.beforeSend!();
    expect(!!register).toBe(!manual);
    expect(delta).toBeUndefined();
    register?.(submit);
    signal.addEventListener("abort",()=>reply.reject(signal.reason),{once:true});
    return reply.promise;
  }},()=>"idle",()=>{},()=>{});
  const agent=store.assistant.saveAgent({...initial,paused:false,dreaming:false});
  const chat=await conversation(store,agent,{workerChannel:runner.steering.lookup});
  const task_id=manual ? store.tasks.assign({agent,prompt:launch.message}) : (await chat.approve("thread_launch",launch)).task_id;
  const done=runner.tick();
  const item=store.tasks.supervision.run(agent,{id:task_id});
  expect(item.status).toBe("running");
  const finish=async()=>{reply.resolve("Report");await done;await chat.finish();};
  return {runner,agent,chat,task_id,run_id:item.runId,finish,reply,done};
}

test("auto steers only the requesting chat's run, and only a consumed input enters its history once",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const inputs:string[]=[];
  const {agent,chat,task_id,run_id,finish}=await scenario(fixture,async(input,consumed)=>{
    inputs.push(input.prompt); consumed(); return true;
  });
  const pending=chat.tools.execute("thread_send",send(task_id));
  const review=(await chat.review())!;
  expect(review).toMatchObject({kind:"workers",action:"send",delivery:"steer",destination:{model:"mock"}});
  expect(inputs).toEqual([]);
  await chat.decide(review.id);
  const receipt=JSON.parse(await pending);
  expect(receipt).toMatchObject({task_id,run_id,delivery:"steered"});
  expect(await chat.approve("thread_send",send(task_id,"queue"))).toEqual({...receipt,delivery:"duplicate"});
  expect(inputs.map(prompt=>JSON.parse(prompt))).toEqual([{source:"agent_follow_up",request:"Shorter"}]);
  expect(store.tasks.followUps.list(agent,task_id)).toEqual([]);
  await finish();
  const reopened=fixture.reopen();
  const task=reopened.tasks.inbox(agent).tasks[0]!;
  expect(task.status).toBe("completed");
  expect(reopened.tasks.history(task)).toEqual([{role:"user",body:"Draft"},{role:"user",body:"Shorter"},{role:"assistant",body:"Report"}]);
});

for (const manual of [true,false]) test(`cannot interrupt ${manual ? "a user request" : "a different chat's request"}; auto queues`,async()=>{
  using fixture=new LibraryFixture();
  let calls=0;
  const run=await scenario(fixture,async()=>{ calls++;return true; },manual);
  const {store}=fixture;
  const other=manual ? run.chat : await conversation(store,run.agent,{workerChannel:run.runner.steering.lookup});
  if (!manual) expect(other.thread).not.toBe(run.chat.thread);
  for (const mode of ["steer","restart","",null]) {
    await expect(Promise.resolve(other.tools.execute("thread_send",{...send(run.task_id),mode}))).rejects.toThrow();
    expect(await other.review()).toBeUndefined();
  }
  const receipt=await other.approve("thread_send",send(run.task_id));
  expect(receipt.delivery).toBe("queued");
  expect(receipt.run_id).not.toBe(run.run_id);
  expect(calls).toBe(0);
  if (!manual) await other.finish();
  await run.finish();
});

test("an unconfirmed provider delivery is never repeated or silently converted into queued work",async()=>{
  using fixture=new LibraryFixture();
  let calls=0;
  const {chat,task_id,agent,finish}=await scenario(fixture,async()=>{calls++;throw new Error("Lost confirmation");});
  await expect(chat.approve("thread_send",send(task_id))).rejects.toThrow("Lost confirmation");
  await expect(Promise.resolve(chat.tools.execute("thread_send",send(task_id,"queue")))).rejects.toThrow("unconfirmed");
  expect(calls).toBe(1);
  expect(fixture.store.tasks.followUps.list(agent,task_id)).toEqual([]);
  await finish();
});

test("a refused steer can only become a separate run after a new confirmation",async()=>{
  using fixture=new LibraryFixture();
  const {chat,task_id,agent,finish}=await scenario(fixture,async()=>false);
  await expect(chat.approve("thread_send",send(task_id,"steer"))).rejects.toThrow("did not accept");
  expect(fixture.store.tasks.followUps.list(agent,task_id)).toEqual([]);
  const queued=await chat.approve("thread_send",send(task_id,"queue"));
  expect(queued.delivery).toBe("queued");
  await finish();
  const {tasks}=fixture.store;
  expect(tasks.history(tasks.inbox(agent).tasks[0]!)).toHaveLength(2);
});

test("an approval for a finished worker cannot be redirected to a later run",async()=>{
  using fixture=new LibraryFixture();
  let sent=false;
  const {chat,task_id,agent,reply,done,finish}=await scenario(fixture,async()=>{sent=true;return true;});
  const pending=chat.tools.execute("thread_send",send(task_id));
  const review=(await chat.review())!;
  reply.resolve("Done");
  await done;
  await chat.decide(review.id);
  await expect(Promise.resolve(pending)).rejects.toThrow("Task changed");
  expect(sent).toBeFalse();
  expect(fixture.store.tasks.followUps.list(agent,task_id)).toEqual([]);
  await finish();
});

for (const later of [false,true]) test(`a delayed receipt clears only the original resolution, subsequent changes: ${later}`,async()=>{
  using fixture=new LibraryFixture();
  const submitted=Promise.withResolvers<()=>void>();
  const received=Promise.withResolvers<boolean>();
  const {chat,task_id,agent,finish}=await scenario(fixture,async(_,consumed)=>{submitted.resolve(consumed);return received.promise;});
  const {tasks}=fixture.store;
  function resolve(resolution:"done"|null) {
    const {placement,status,revision,resolution:expected}=tasks.inbox(agent).tasks[0]!;
    tasks.resolveTask({id:task_id,agent,revision,placement,status,expected,resolution});
  }
  resolve("done");
  const pending=chat.approve("thread_send",send(task_id,"steer"));
  const consume=await submitted.promise;
  if (later) { resolve(null); resolve("done"); }
  consume();received.resolve(true);
  expect((await pending).delivery).toBe("steered");
  await finish();
  expect(tasks.inbox(agent).tasks[0]!.resolution).toBe(later ? "done" : null);
});
