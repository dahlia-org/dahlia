import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import { databaseName, Store } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;
const model={provider:"fixture",model:"mock"};

function assign(store:Store,thread?:string) {
  const question=store.assistant.acceptQuestion({...personal,thread,prompt:"Original"},{manual:true});
  const {id}=store.delegations.launch({parent:question.thread,attempt:question.attempt,connection:"fixture",model,recipient:model,
    request:"check",title:"Research",prompt:"Private task"});
  return {question,id};
}

test("the helper moves from its question to its reply, not a later turn or the model's context",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {assistant,delegations}=store;
  const {question,id}=assign(store);
  const {thread}=question;
  const page=()=>assistant.conversationDetail(personal,thread);
  expect(page().messages[0]?.helpers).toMatchObject([{id,started:null,finished:null,status:"queued"}]);
  const job=delegations.next(true,[])!;
  delegations.begin(job);
  const running=page().messages[0]!.helpers![0]!;
  expect(running.started).toBeGreaterThanOrEqual(running.created);
  expect(running.finished).toBeNull();
  assistant.acceptInstruction({...personal,thread,prompt:"Please continue"},question);
  assistant.finishQuestion(personal,question,"Parent answer");
  delegations.finish(job,"Private result");
  const completed=page().messages[2]!.helpers![0]!;
  expect(completed.finished).toBeGreaterThanOrEqual(running.started!);
  const relay=delegations.next(true,[])!;
  delegations.begin(relay);
  delegations.finish(relay,"Private summary".padEnd(500,"あ"));
  expect(assistant.thread(personal,thread)?.unreadReply).toBe(question.attempt);
  expect(delegations.list(thread).items[0]?.summary).toHaveLength(240);
  expect(delegations.details(thread,id).summary).toHaveLength(500);
  expect(assistant.thread(personal,thread)?.unreadReply).toBe(question.attempt);
  assistant.markChatRead({...personal,...question});
  expect(page().messages.map(message=>message.helpers?.[0]?.id)).toEqual([undefined,undefined,id]);
  expect(page().messages[2]?.helpers?.[0]).toMatchObject({...completed,delivery:"notified",summary:"Private summary".padEnd(240,"あ")});
  for (const projection of [assistant.chatContext(personal,thread),assistant.modelHistory(personal,thread),assistant.threadReference(thread)]) {
    expect(JSON.stringify(projection)).not.toContain(id);
    expect(JSON.stringify(projection)).not.toContain("Private");
  }
  for (let index=0;index<40;index++) assistant.append(personal,thread,"user",`Follow up ${index}`);
  const newest=page();
  expect(newest.messages.flatMap(message=>message.helpers ?? [])).toBeEmpty();
  const older=fixture.reopen().assistant.conversationDetail(personal,thread,newest.before);
  expect(older.messages.flatMap(message=>message.helpers ?? [])).toMatchObject([{id,finished:completed.finished}]);
});

test("when the parent fails, a stopped helper stays on its question across later answers",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {question,id}=assign(store);
  expect(store.delegations.cancel(question.thread,id)).toBeTrue();
  store.assistant.failQuestion(question,true,true);
  const next=store.assistant.acceptQuestion({...personal,thread:question.thread,prompt:"Other"},{manual:true});
  store.assistant.finishQuestion(personal,next,"New answer");
  const {messages}=fixture.reopen().assistant.conversationDetail(personal,question.thread);
  expect(messages.map(message=>message.helpers?.[0]?.id)).toEqual([id,undefined,undefined]);
  expect(messages[0]?.helpers?.[0]).toMatchObject({started:null,finished:expect.any(Number),status:"cancelled"});
});

test("v68 restores only exact matches, preserving older unplaced tasks without invented timestamps",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const first=assign(store);
  const {thread}=first.question;
  store.delegations.cancel(thread,first.id);
  store.assistant.finishQuestion(personal,first.question,"Earlier answer");
  const second=assign(store,thread);
  store.delegations.cancel(thread,second.id);
  store.assistant.finishQuestion(personal,second.question,"Later answer");
  store.close();
  const database=new Database(join(fixture.root,databaseName));
  try {
    database.exec(`DROP INDEX delegated_by_anchor; ALTER TABLE delegated_tasks DROP COLUMN anchor;
      ALTER TABLE delegated_tasks DROP COLUMN started; ALTER TABLE delegated_tasks DROP COLUMN finished; PRAGMA user_version=68`);
  } finally { database.close(); }
  fixture.store=new Store(fixture.root);
  const {assistant,delegations}=fixture.store;
  expect(delegations.list(thread).items.map(item=>item.id)).toEqual([second.id,first.id]);
  expect(delegations.details(thread,first.id)).toMatchObject({prompt:"Private task",started:null,finished:null});
  assistant.markChatRead({...personal,...second.question});
  const {messages}=assistant.conversationDetail(personal,thread);
  expect(messages.map(message=>message.helpers?.[0]?.id)).toEqual([undefined,undefined,undefined,second.id]);
  expect(messages[3]?.helpers?.[0]).toMatchObject({started:null,finished:null});
});
