import { expect, test } from "bun:test";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active = {...initial,paused:false};
const launch = {client_request_id:"work-1",message:"Summarize the brief"};

test("delegation needs confirmation, links only the source chat and deduplicates across restarts",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const {tools,api,target,thread,review,decide,approve,finish} = await conversation(store,agent);
  const pending = tools.execute("thread_launch",launch);
  expect(await review()).toMatchObject({kind:"workers",action:"launch",message:launch.message});
  expect(store.tasks.inbox(agent).tasks).toHaveLength(0);
  await decide((await review())!.id);
  const receipt = JSON.parse(await pending);
  expect(receipt).toMatchObject({success:true,delivery:"queued"});
  const {task_id} = receipt;
  expect(await approve("thread_launch",launch)).toMatchObject({task_id,delivery:"duplicate"});
  await expect(approve("thread_launch",{...launch,message:"Different"})).rejects.toThrow();
  expect(store.tasks.inbox(agent).tasks).toHaveLength(1);
  expect((await api.conversations({...target,thread})).workers).toMatchObject([{id:task_id,thread:null,status:"pending"}]);
  const other = store.assistant.append(target,undefined,"user","Other conversation");
  expect((await api.conversations({...target,thread:other})).workers).toEqual([]);
  await finish();
  const reopened = fixture.reopen();
  const task = reopened.tasks.claim()!;
  expect(task).toMatchObject({id:task_id,searchGrant:null});
  expect(reopened.tasks.history(task)).toBeUndefined();
  reopened.tasks.finish(task,{body:"Report"});
  const result = reopened.tasks.inbox(agent).tasks[0]!;
  expect(reopened.tasks.supervision.links(agent,thread)).toMatchObject([{id:task_id,thread:result.thread,status:"completed"}]);
  reopened.assistant.update({...target,thread:result.thread!,archived:true});
  expect(reopened.tasks.supervision.links(agent,thread)).toEqual([]);
  expect(()=>reopened.tasks.supervision.snapshot(agent,task_id)).toThrow();
  reopened.assistant.removeAgent({id:agent,revision:reopened.assistant.agent(agent).revision,trashHome:false});
  expect(reopened.tasks.supervision.tracks(task_id)).toBe(false);
});

test("worker reads and follow-ups exclude manual chat, preserve unread state and never accept a suggestion",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const {target,tools,approve,finish} = await conversation(store,agent);
  const task_id = store.tasks.assign({agent,prompt:"Plan"});
  store.tasks.finish(store.tasks.claim()!,{kind:"question",body:"When?"});
  const first = store.tasks.inbox(agent).tasks[0]!;
  store.assistant.append(target,first.thread!,"assistant","Manual reply");
  const read = await approve("thread_read",{task_id});
  expect(read).toMatchObject({prompt:"Plan",result:"When?",notice:"question",next_offset:null});
  expect(JSON.stringify(read)).not.toContain("Manual");
  expect(store.tasks.inbox(agent).tasks[0]!.seen).toBe(false);
  const send = {task_id,client_request_id:"answer",message:"Tomorrow"};
  expect(await approve("thread_send",send)).toMatchObject({task_id,delivery:"queued"});
  const task = store.tasks.claim()!;
  expect(task).toMatchObject({id:task_id,prompt:"Tomorrow",searchGrant:null});
  expect(store.tasks.history(task)).toEqual([{role:"user",body:"Plan"},{role:"assistant",body:"When?"}]);
  store.tasks.finish(task,{kind:"suggestion",body:"Proceed?"});
  await expect(Promise.resolve(tools.execute("thread_send",{...send,client_request_id:"yes",message:"Yes"}))).rejects.toThrow();
  expect(store.tasks.inbox(agent).tasks[0]!.notice).toBe("suggestion");
  await finish();
});

test("list and result cursors keep tied timestamps and unicode intact and do not expose other agents",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const {approve,tools,review,finish} = await conversation(store,agent);
  const ids = Array.from({length:13},(_,index)=>store.tasks.assign({agent,prompt:`Item ${index}`},100));
  const task_id = ids[0];
  const other = store.assistant.saveAgent({...active,name:"Other"});
  const foreign = store.tasks.assign({agent:other,prompt:"Private"});
  const body = "🙂".repeat(24000)+"終";
  store.tasks.finish(store.tasks.claim()!,{body});
  const first = await approve("thread_list",{});
  expect(first.tasks.map((item:{task_id:string})=>item.task_id)).toEqual(ids.slice(1).reverse());
  const last = await approve("thread_list",{cursor:first.next_cursor});
  expect(last.tasks).toMatchObject([{task_id,status:"completed",title:"Item 0"}]);
  expect(last.next_cursor).toBeNull();
  const page = await approve("thread_read",{task_id});
  expect(page.next_offset).toBe(24000);
  const tail = await approve("thread_read",{task_id,offset:page.next_offset});
  expect(tail.next_offset).toBeNull();
  expect(page.result+tail.result).toBe(body);
  for (const name of ["thread_read","thread_send","thread_interrupt"]) {
    await expect(Promise.resolve(tools.execute(name,{task_id:foreign,...(name==="thread_send" ? launch : {})}))).rejects.toThrow();
    expect(await review()).toBeUndefined();
  }
  await finish();
});

test("declining, disabling and changing a task during review prevent execution; late replies stay cancelled",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const {tools,review,decide,approve,finish} = await conversation(store,agent);
  const pending = tools.execute("thread_launch",launch);
  await decide((await review())!.id,false);
  expect(JSON.parse(await pending).success).toBe(false);
  expect(store.tasks.claim()).toBeNull();
  const prompt = "依頼".repeat(120);
  const task_id = store.tasks.assign({agent,prompt});
  const stop = tools.execute("thread_interrupt",{task_id});
  expect(await review()).toMatchObject({action:"interrupt",prompt});
  const task = store.tasks.claim()!;
  await decide((await review())!.id);
  await expect(Promise.resolve(stop)).rejects.toThrow();
  expect(store.tasks.ready(task)).toBe(true);
  expect(await approve("thread_interrupt",{task_id})).toMatchObject({task_id,status:"cancelled"});
  expect(store.tasks.finish(task,{body:"Late"})).toBe(false);
  expect(store.tasks.inbox(agent).tasks[0]!).toMatchObject({status:"cancelled",thread:null});
  await finish();
  store.assistant.saveAgent({...store.assistant.agent(agent),paused:true});
  const paused = await conversation(store,agent);
  expect(paused.tools.definitions.map(item=>item.name).filter(name=>name.startsWith("thread_"))).toEqual([
    "thread_list","thread_search","thread_read","thread_update","thread_interrupt","thread_wait",
  ]);
  await paused.finish();
});
