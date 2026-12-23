import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import type { Task, TaskNotice, TaskResolution } from "../src/contract/tasks";
import { workerTools } from "../src/main/agent-actions/workers";
import { databaseName, type Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false};

test("a restricted agent cannot request helper metadata via thread_list",()=>{
  for (const denied of [["task_status"],["task_*"],[]]) {
    const bundle={skills:[],tools:{denied,workers:{denied:[]}}};
    const list=workerTools({...active,bundle}).find(item=>item.name==="thread_list")!;
    expect(Object.hasOwn(list.inputSchema.properties,"include_subagents")).toBe(!denied.length);
    expect(list.description.includes("include_subagents")).toBe(!denied.length);
  }
});

test("mixed task pages keep ties across both cursor types and reject a foreign child cursor",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const helper=await chat.approve("delegate_task",{task:"Research",client_request_id:"research"});
  await Bun.sleep(0);
  const {created}=store.delegations.read(chat.thread,helper.task_id);
  const older=Array.from({length:13},(_,index)=>store.tasks.assign({agent,prompt:`Older ${index}`},created));
  const newer=Array.from({length:11},(_,index)=>store.tasks.assign({agent,prompt:`Newer ${index}`},created+1));
  const list=(cursor?:string)=>chat.approve("thread_list",{include_subagents:true,cursor});
  const ids=(page:{tasks:{task_id:string}[]})=>page.tasks.map(item=>item.task_id);
  const first=await list();
  expect(ids(first)).toEqual([...newer.toReversed(),helper.task_id]);
  expect(first.next_cursor).toBe(`helper:${helper.task_id}`);
  const other=store.assistant.saveAgent({...active,name:"Other"});
  const another=store.assistant.append(chat.target,undefined,"user","Different chat");
  expect(()=>store.tasks.supervision.listWithHelpers(other,chat.thread,first.next_cursor)).toThrow();
  expect(()=>store.tasks.supervision.listWithHelpers(agent,another,first.next_cursor)).toThrow();
  await expect(Promise.resolve(chat.tools.execute("thread_list",{cursor:first.next_cursor}))).rejects.toThrow();
  store.tasks.assign({agent,prompt:"Added later"},created+2);
  const second=await list(first.next_cursor);
  expect(ids(second)).toEqual(older.toReversed().slice(0,12));
  expect(second.next_cursor).toBe(`worker:${older[1]}`);
  const third=await list(second.next_cursor);
  expect(ids(third)).toEqual([older[0]!]);
  expect(third.next_cursor).toBeNull();
  await chat.finish();
});

function report(store:Store,agent:string,prompt:string,body:string,kind:TaskNotice="report") {
  const id=store.tasks.assign({agent,prompt});
  store.tasks.finish(store.tasks.claim()!,{body,kind});
  return store.tasks.inbox(agent,"all",undefined,id).tasks[0]!;
}

function change({id,agent,revision,status,placement,resolution:expected}:Task,resolution:TaskResolution|null) {
  return {id,agent,revision,status,placement,expected,resolution};
}

async function search(chat:Awaited<ReturnType<typeof conversation>>,query:string) {
  const result=chat.tools.execute("thread_search",{query});
  for (let attempt=0;attempt<100;attempt++) {
    const review=await chat.review();
    if (review) return {review,result};
    await Bun.sleep(1);
  }
  throw new Error("Missing task search review");
}

test("worker search normalizes title, earlier requests and results but never matches private turns or another agent",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const other=store.assistant.saveAgent({...active,name:"Other"});
  const chat=await conversation(store,agent);
  const task=report(store,agent,"月次 ＤＲＡＦＴ","調査結果のみ 🤝");
  const thread=task.thread!;
  store.tasks.reply({...task,action:"followUp",prompt:"要約"});
  store.tasks.finish(store.tasks.claim()!,{body:"新しい報告"});
  store.assistant.update({...chat.target,thread,title:"進捗"});
  store.assistant.append(chat.target,thread,"assistant","非公開");
  report(store,other,"進捗 draft 調査結果","Other agent");
  const archived=report(store,agent,"進捗 draft 調査結果","Archived");
  store.assistant.update({...chat.target,thread:archived.thread!,archived:true});
  const {review,result}=await search(chat,"進捗　draft 調査結果");
  expect(review).toMatchObject({action:"search",items:[{id:task.id,title:"進捗"}],more:false});
  expect(JSON.stringify(review)).not.toContain("🤝");
  await chat.decide(review.id);
  const page=JSON.parse(await result);
  expect(page.tasks).toMatchObject([{thread_id:thread,task_id:task.id,title:"進捗",resolution:null}]);
  expect(JSON.stringify(page)).not.toContain("🤝");
  const privateSearch=await search(chat,"非公開");
  await chat.decide(privateSearch.review.id);
  expect(JSON.parse(await privateSearch.result).tasks).toEqual([]);
  const stale=await search(chat,"進捗");
  store.assistant.update({...chat.target,thread,archived:true});
  await chat.decide(stale.review.id);
  await expect(Promise.resolve(stale.result)).rejects.toThrow("changed");
  await chat.finish();
});

test("worker search pages tied times through sparse matches and stops on cancellation",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent(active);
  const ids=Array.from({length:27},(_,index)=>tasks.assign({agent,prompt:index%2 ? "other" : `100%_ ${index}`},10));
  const controller=new AbortController();
  const read=(cursor:string|null)=>tasks.supervision.search(agent,"%_",cursor,controller.signal);
  const first=await read(null);
  const last=await read(first.next);
  expect(first.items).toHaveLength(12);
  expect([...first.items,...last.items].map(item=>item.id)).toEqual(ids.filter((_,index)=>index%2===0).reverse());
  expect(last.next).toBeNull();
  for (const value of [" ","\0","a".repeat(257)]) {
    await expect(tasks.supervision.search(agent,value,null,controller.signal)).rejects.toThrow();
  }
  controller.abort();
  await expect(read(null)).rejects.toThrow();
});

test("approved renames and task decisions survive reopen without answering a suggestion or consuming unread state",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const task=report(store,agent,"Plan","Proceed?","suggestion");
  const chat=await conversation(store,agent);
  const {thread_id}= (await chat.approve("thread_list",{})).tasks[0];
  expect(thread_id).toBe(task.thread);
  const rename=chat.tools.execute("thread_update",{thread_id,title:"  報告書  "});
  const preview=(await chat.review())!;
  expect(preview).toMatchObject({action:"rename",before:"Plan",after:"報告書"});
  expect(store.tasks.supervision.snapshot(agent,task.id).item.title).toBe("Plan");
  await chat.decide(preview.id);
  expect(JSON.parse(await rename).title).toBe("報告書");
  expect(await chat.approve("task_finish",{thread_id,status:"dismissed"})).toMatchObject({status:"dismissed"});
  await chat.finish();
  const {tasks,assistant}=fixture.reopen();
  expect(tasks.counts().total).toBe(1);
  const resolved=tasks.inbox(agent,"resolved").tasks[0]!;
  expect(resolved).toMatchObject({prompt:"Plan",preview:"Proceed?",seen:false,notice:"suggestion",resolution:"dismissed",placement:"settled"});
  expect(tasks.supervision.list(agent,null).items[0]?.title).toBe("報告書");
  expect(assistant.conversations(chat.target,thread_id).threads.find(row=>row.id===thread_id)?.worker?.resolution).toBe("dismissed");
  tasks.resolveTask(change(resolved,null));
  expect(tasks.inbox(agent,"resolved").tasks).toEqual([]);
  expect(tasks.inbox(agent,"unread").tasks[0]).toMatchObject({notice:"suggestion",placement:"continued",resolution:null});
  expect(()=>tasks.resolveTask(change(resolved,null))).toThrow();
});

test("rename and finish reject other agents, ordinary chats, invalid input and stale reviews",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const other=store.assistant.saveAgent({...active,name:"Other"});
  const chat=await conversation(store,agent);
  const task=report(store,agent,"Original","Outcome");
  const foreign=report(store,other,"Foreign","Outcome");
  for (const thread_id of [chat.thread,foreign.thread,task.id]) {
    await expect(Promise.resolve(chat.tools.execute("thread_update",{thread_id,title:"Rename"}))).rejects.toThrow();
    await expect(Promise.resolve(chat.tools.execute("task_finish",{thread_id,status:"done"}))).rejects.toThrow();
  }
  const thread_id=task.thread!;
  for (const title of ["\n","Bad\nname","a".repeat(141)]) {
    await expect(Promise.resolve(chat.tools.execute("thread_update",{thread_id,title}))).rejects.toThrow();
  }
  await expect(Promise.resolve(chat.tools.execute("task_finish",{thread_id,status:"cancelled"}))).rejects.toThrow();
  expect(await chat.review()).toBeUndefined();
  const pending=chat.tools.execute("thread_update",{thread_id,title:"New title"});
  store.assistant.update({...chat.target,thread:thread_id,title:"Edited"});
  await chat.decide((await chat.review())!.id);
  await expect(Promise.resolve(pending)).rejects.toThrow("changed");
  const stale=chat.tools.execute("task_finish",{thread_id,status:"done"});
  store.assistant.append(chat.target,thread_id,"user","Personal");
  await chat.decide((await chat.review())!.id);
  await expect(Promise.resolve(stale)).rejects.toThrow("changed");
  expect(store.tasks.supervision.target(agent,thread_id).item).toMatchObject({title:"Edited",resolution:null});
  await chat.finish();
});

test("declined resolution leaves the task intact and cannot be retried in the same turn",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const task=report(store,agent,"Review","An answer");
  const chat=await conversation(store,agent);
  const args={thread_id:task.thread,status:"done"};
  const denied=chat.tools.execute("task_finish",args);
  await chat.decide((await chat.review())!.id,false);
  expect(JSON.parse(await denied).success).toBe(false);
  await expect(Promise.resolve(chat.tools.execute("task_finish",args))).rejects.toThrow();
  expect(store.tasks.inbox(agent).tasks).toEqual([task]);
  await chat.finish();
});

test("a resolution does not cancel an active run, and only an accepted follow-up or retry clears it",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {assistant,tasks}=store;
  const agent=assistant.saveAgent(active);
  const id=tasks.assign({agent,prompt:"Plan"});
  const running=tasks.claim()!;
  tasks.resolveTask(change(running,"done"));
  expect(tasks.inbox(agent,"active").tasks[0]).toMatchObject({status:"running",placement:"settling",resolution:"done"});
  expect(tasks.finish(running,{body:"When?",kind:"question"})).toBe(true);
  const answered=tasks.inbox(agent,"resolved").tasks[0]!;
  expect(answered).toMatchObject({placement:"settled",seen:false,notice:"question"});
  expect(()=>tasks.reply({...answered,action:"followUp",prompt:"Bad"})).toThrow();
  expect(tasks.inbox(agent,"resolved").tasks).toHaveLength(1);
  const chat=await conversation(store,agent);
  await chat.approve("thread_send",{task_id:id,client_request_id:"answer",message:"Tomorrow"});
  expect(tasks.inbox(agent,"resolved").tasks).toEqual([]);
  const follow=tasks.claim()!;
  await chat.approve("task_finish",{thread_id:answered.thread,status:"done"});
  expect(tasks.finish(follow,{error:"Stop"})).toBe(true);
  expect(assistant.conversations(chat.target).threads.find(row=>row.id===answered.thread)?.settled).toBe(true);
  tasks.changeTask({id,agent,action:"retry",expected:tasks.models.manual()});
  expect(tasks.inbox(agent,"active").tasks[0]).toMatchObject({placement:"active",resolution:null});
  await chat.finish();
});

test("v56 migration never infers task resolution from a settled report",()=>{
  using fixture=new LibraryFixture();
  const agent=fixture.store.assistant.saveAgent(active);
  report(fixture.store,agent,"Before migration","Report");
  fixture.store.close();
  const old=new Database(join(fixture.root,databaseName));
  old.exec(`DROP TRIGGER preserve_later_worker_resolution;
    ALTER TABLE tasks DROP COLUMN resolution;
    PRAGMA user_version=56`);
  old.close();
  const {tasks}=fixture.reopen();
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({resolution:null,placement:"settled",seen:false});
  expect(tasks.inbox(agent,"resolved").tasks).toHaveLength(0);
});
