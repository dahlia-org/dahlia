import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import { type ChatTarget, emptyMemory } from "../src/contract/assistant";
import { databaseName, Store } from "../src/storage/store";
import { hasUnread } from "../src/ui/chat/thread-selection";
import { readableFraction, replyReceipt } from "../src/ui/chat/reply-receipt";
import { LibraryFixture } from "./fixtures/library";

const personal:ChatTarget={id:"",scope:"personal"};

test("read receipts need meaningful content for short and scrolling answers",()=>{
  expect(readableFraction(90,300)).toBe(0.5);
  expect(readableFraction(1200,300)).toBe(0.125);
  expect(readableFraction(200,10)).toBe(0.16);
  expect(readableFraction(20,300)).toBe(1);
});

function clock() {
  const queue=new Map<()=>void,number>();
  return {
    schedule(delay:number,run:()=>void) {
      queue.set(run,delay);
      return ()=>{queue.delete(run);};
    },
    delays:()=>[...queue.values()],
    async fire() {
      const [run]=queue.keys();
      if (!run) throw new Error("No scheduled receipt");
      queue.delete(run);
      await run();
    },
  };
}

test("a failed receipt retries while visible, with one call in flight and no retries after success",async()=>{
  const timer=clock();
  let calls=0;
  const pending=Promise.withResolvers<void>();
  const receipt=replyReceipt(()=>true,async()=>{
    if (++calls===1) await pending.promise;
  },timer.schedule);
  receipt.refresh();
  receipt.refresh();
  expect(timer.delays()).toEqual([350]);
  const first=timer.fire();
  receipt.refresh();
  expect(timer.delays()).toEqual([]);
  pending.reject(new Error("offline"));
  await first;
  expect(timer.delays()).toEqual([500]);
  await timer.fire();
  receipt.refresh();
  expect(calls).toBe(2);
  expect(timer.delays()).toEqual([]);
});

test("receipt retries are bounded and never cross visibility, disposal or a replaced answer",async()=>{
  const timer=clock();
  let visible=true,calls=0;
  const receipt=replyReceipt(()=>visible,async()=>{ calls++; throw new Error("offline"); },timer.schedule);
  receipt.refresh();
  visible=false;
  await timer.fire();
  expect(calls).toBe(0);
  visible=true;
  receipt.refresh();
  for (const delay of [350,500,1500,4000]) {
    expect(timer.delays()).toEqual([delay]);
    await timer.fire();
  }
  receipt.refresh();
  expect(timer.delays()).toEqual([]);
  visible=false;
  receipt.refresh();
  visible=true;
  receipt.refresh();
  expect(timer.delays()).toEqual([350]);
  const last=timer.fire();
  receipt.dispose();
  await last;
  expect(timer.delays()).toEqual([]);
});

function answer(store:Store,target:ChatTarget,thread?:string) {
  const question=store.assistant.acceptQuestion({...target,thread,prompt:"Question"},{manual:true});
  store.assistant.finishQuestion(target,question,"Answer");
  return {...target,...question};
}

test("a delayed receipt never clears a newer answer or a different chat",()=>{
  using fixture=new LibraryFixture();
  const first=answer(fixture.store,personal);
  const second=answer(fixture.store,personal,first.thread);
  const other=answer(fixture.store,{id:fixture.id});
  const {assistant}=fixture.reopen();
  expect(assistant.markChatRead(first)).toBe(false);
  expect(()=>assistant.markChatRead({...other,id:fixture.other})).toThrow("会話が見つかりません");
  expect(()=>assistant.markChatRead({...other,...personal})).toThrow("会話が見つかりません");
  expect(assistant.markChatRead({...other,attempt:second.attempt})).toBe(false);
  expect(assistant.thread(other,other.thread)?.unreadReply).toBe(other.attempt);
  expect(assistant.conversationDetail(personal,first.thread).visibleReply).toEqual({index:3,attempt:second.attempt});
  const snapshot=assistant.thread(personal,first.thread)!;
  expect(hasUnread(snapshot)).toBe(true);
  expect(assistant.markChatRead(second)).toBe(true);
  expect(assistant.markChatRead(second)).toBe(false);
  expect(fixture.reopen().assistant.thread(personal,first.thread)).toEqual({...snapshot,unreadReply:undefined});
});

test("only a page containing the exact answer has a receipt; model context and references do not",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const reply=answer(fixture.store,personal);
  const position=assistant.thread(personal,reply.thread)!.last!;
  for (let index=0;index<40;index++) {
    assistant.append(personal,undefined,"user","Other");
    assistant.append(personal,reply.thread,"user",`Follow up ${index}`);
  }
  const latest=assistant.conversationDetail(personal,reply.thread);
  expect(latest.visibleReply).toBeUndefined();
  expect(assistant.conversationDetail(personal,reply.thread,latest.before).visibleReply).toEqual({index:1,attempt:reply.attempt});
  expect(assistant.conversationDetail(personal,reply.thread,position).visibleReply).toBeUndefined();
  expect(JSON.stringify(assistant.chatContext(personal,reply.thread,position+1))).not.toContain(reply.attempt);
  expect(JSON.stringify(assistant.threadReference(reply.thread,position))).not.toContain(reply.attempt);
  expect(assistant.thread(personal,reply.thread)?.unreadReply).toBe(reply.attempt);
});

test("failed runs and task replies leave the last manual receipt and task decisions independent",()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const id=assistant.saveAgent({id:"",name:"Guide",soul:"",memory:emptyMemory,skills:[],remember:false,dreaming:false,
    paused:false,revision:0,language:"日本語"});
  const agent={id,scope:"agent"} as const;
  const task=tasks.assign({agent:id,prompt:"Check"});
  tasks.finish(tasks.claim()!,{body:"Question",kind:"question"});
  const row=assistant.threads(agent)[0]!;
  expect(row.unreadReply).toBeUndefined();
  expect(hasUnread(row)).toBe(true);
  const receipt=answer(fixture.store,agent,row.id);
  const failed=assistant.acceptQuestion({...agent,thread:row.id,prompt:"Another"},{manual:true});
  assistant.failQuestion(failed,true,false);
  expect(assistant.thread(agent,row.id)?.unreadReply).toBe(receipt.attempt);
  expect(assistant.markChatRead(receipt)).toBe(true);
  expect(assistant.thread(agent,row.id)?.worker).toMatchObject({id:task,seen:false,notice:"question"});
  expect(tasks.counts().total).toBe(1);
});

test("v43 upgrade preserves old replies without inventing unread history",()=>{
  using fixture=new LibraryFixture();
  const thread=fixture.store.assistant.append(personal,undefined,"assistant","Old answer");
  fixture.store.close();
  const database=new Database(join(fixture.root,databaseName));
  database.exec("DROP INDEX unread_replies; ALTER TABLE messages DROP COLUMN unread_reply; PRAGMA user_version=43");
  database.close();
  fixture.store=new Store(fixture.root);
  expect(fixture.store.assistant.conversationDetail(personal,thread).messages[0]?.body).toBe("Old answer");
  expect(fixture.store.assistant.thread(personal,thread)?.unreadReply).toBeUndefined();
  const receipt=answer(fixture.store,personal,thread);
  expect(fixture.reopen().assistant.thread(personal,thread)?.unreadReply).toBe(receipt.attempt);
});
