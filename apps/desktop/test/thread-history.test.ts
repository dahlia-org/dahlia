import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import { databaseName, Store } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";
import { begin, personal, until } from "./fixtures/thread-conversation";

function upgrade(fixture:LibraryFixture,prepare?:(database:Database)=>void) {
  fixture.store.close();
  const database=new Database(join(fixture.root,databaseName));
  try {
    database.exec(`DROP INDEX thread_runs_anchor; DROP INDEX thread_runs_attempt; DROP INDEX thread_runs_incoming;
      ALTER TABLE thread_runs DROP COLUMN reply_position; ALTER TABLE thread_runs DROP COLUMN context_digest;
      ALTER TABLE thread_requests DROP COLUMN receipt; PRAGMA user_version=67`);
    prepare?.(database);
  } finally { database.close(); }
  fixture.store=new Store(fixture.root);
  return fixture.store;
}

test("v67 upgrade preserves one reply group across page boundaries without sharing display data",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const {thread_id,run_id}=await chat.approve("thread_launch",{title:"Research",message:"Private task",client_request_id:"start"});
  await until(()=>chat.store.threadRuns.read(chat.thread,thread_id,run_id).status==="completed");
  await chat.finish();
  const {assistant}=upgrade(fixture);
  const initial=assistant.conversationDetail(personal,chat.thread);
  expect(initial.messages[0]?.requests).toBeUndefined();
  expect(initial.messages[1]?.requests).toMatchObject([{id:run_id,title:"Research"}]);
  for (const projection of [assistant.chatContext(personal,chat.thread),assistant.modelHistory(personal,chat.thread),
    assistant.threadReference(chat.thread)]) {
    expect(JSON.stringify(projection)).not.toContain(run_id);
    expect(JSON.stringify(projection)).not.toContain("Private task");
  }
  for (let index=0;index<40;index++) assistant.append(personal,chat.thread,"user",`Follow up ${index}`);
  const newest=assistant.conversationDetail(personal,chat.thread);
  expect(newest.messages).toHaveLength(40);
  expect(newest.messages.flatMap(item=>item.requests ?? [])).toBeEmpty();
  const older=assistant.conversationDetail(personal,chat.thread,newest.before);
  expect(older.messages.map(item=>item.body)).toEqual(["Private parent message","Parent finished"]);
  expect(older.messages.flatMap(item=>item.requests?.map(run=>run.id) ?? [])).toEqual([run_id]);
});

test("v67 notices keep their own finish time, never the receipt time or a newer run's time",async()=>{
  using fixture=new LibraryFixture();
  const thread_id=fixture.store.assistant.append(personal,undefined,"user","Editor");
  const chat=await begin(fixture);
  const send=(message:string)=>chat.approve("thread_send",{thread_id,message,client_request_id:message,mode:"queue"});
  const first=await send("first");
  await until(()=>chat.store.threadRuns.read(chat.thread,thread_id,first.run_id).status==="completed");
  const second=await send("second");
  await until(()=>chat.store.threadRuns.read(chat.thread,thread_id,second.run_id).status==="completed");
  await chat.finish();
  const {assistant}=upgrade(fixture,database=>{
    database.run("UPDATE thread_runs SET finished=CASE WHEN id=? THEN 123456 END",[first.run_id]);
  });
  const {messages}=assistant.conversationDetail(personal,chat.thread);
  expect(messages.filter(item=>item.notice).map(item=>item.notice?.finished)).toEqual([123456,null]);
  expect(messages.flatMap(item=>item.requests?.map(run=>run.id) ?? [])).toEqual([second.run_id,first.run_id]);
  for (const projection of [assistant.chatContext(personal,chat.thread),assistant.threadReference(chat.thread)]) {
    expect(JSON.stringify(projection)).not.toContain('"notice":');
    expect(JSON.stringify(projection)).not.toContain('"requests":');
  }
});

test("v67 unanswered requests cannot move to a later question's reply",()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  const model={provider:"fixture",model:"mock"};
  const question=assistant.acceptQuestion({...personal,prompt:"Original"},{manual:true});
  const {run}=threadRuns.reserve({parent:question.thread,attempt:question.attempt,connection:"test",model,recipient:model,
    request:"launch",prompt:"Check",route:{title:"Review"}});
  threadRuns.end(run!,"cancelled");
  assistant.failQuestion(question,true,true);
  const next=assistant.acceptQuestion({...personal,thread:question.thread,prompt:"Unrelated"},{manual:true});
  assistant.finishQuestion(personal,next,"Later answer");
  const page=upgrade(fixture).assistant.conversationDetail(personal,question.thread);
  expect(page.messages.map(item=>item.requests?.[0]?.id)).toEqual([run,undefined,undefined]);
});
