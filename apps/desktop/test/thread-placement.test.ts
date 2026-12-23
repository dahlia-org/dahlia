import { expect, setSystemTime, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import type { Thread } from "../src/contract/assistant";
import { databaseName, Store } from "../src/storage/store";
import { extendSelection, placementMarks } from "../src/ui/chat/thread-selection";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={scope:"personal",id:""} as const;

test("a later question changes thread order but not the last reply shown in the sidebar or history",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","first question");
  expect(assistant.thread(personal,thread)?.lastReplyAt).toBeUndefined();
  try {
    assistant.append(personal,thread,"assistant","first answer");
    setSystemTime(Date.now()+60_000);
    assistant.append(personal,thread,"assistant","second answer");
    const answer=assistant.thread(personal,thread)!.updated!;
    setSystemTime(Date.now()+60_000);
    assistant.append(personal,undefined,"assistant","unrelated");
    setSystemTime(Date.now()+60_000);
    assistant.append(personal,thread,"user","unanswered follow-up");
    const latest=assistant.thread(personal,thread)!;
    expect(latest.lastReplyAt).toBe(answer);
    expect(latest.updated).toBeGreaterThan(answer);
    const reopened=fixture.reopen().assistant.conversations(personal);
    expect(reopened.threads[0]).toEqual(latest);
    expect(reopened.threads[1]!.lastReplyAt).toBeGreaterThan(answer);
  } finally { setSystemTime(); }
});

test("moving a chat leaves its transcript editable and never changes its effective model history or update time",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","first");
  const [original]=assistant.conversations(personal).threads;
  const history=assistant.modelHistory(personal,thread);
  const old={...personal,threads:[original!]};
  const other=assistant.append(personal,undefined,"user","second");
  const api=assistantRequests(fixture.store,async()=>"reply");
  expect(await api.placeThreads({...old,settled:true})).toEqual([thread]);
  expect(assistant.modelHistory(personal,thread)).toEqual(history);
  const reopened=fixture.reopen().assistant;
  const threads=()=>reopened.conversations(personal).threads;
  expect(threads().find(row=>row.id===thread)).toMatchObject({archived:false,settled:true,updated:original!.updated});
  reopened.placeThreads({...old,settled:false});
  expect(threads().map(row=>row.id)).toEqual([thread,other]);
  reopened.placeThreads({...old,settled:true});
  reopened.append(personal,thread,"user","continue");
  expect(threads().find(row=>row.id===thread)?.settled).toBe(false);
  expect(reopened.modelHistory(personal,thread).map(item=>item.body)).toEqual(["first","continue"]);
});

test("bulk changes skip busy threads and roll back on an outdated turn, wrong owner, archive or duplicate",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const target={id:fixture.id};
  const first=assistant.append(target,undefined,"user","one");
  const next=assistant.append(target,undefined,"user","two");
  const busy=assistant.acceptQuestion({...target,prompt:"generating"},{manual:true});
  const rows=()=>assistant.conversations(target).threads;
  const chosen=(id:string)=>rows().find(row=>row.id===id)!;
  const place=(...threads:Thread[])=>assistant.placeThreads({...target,threads,settled:true});
  const previous=chosen(next);
  assistant.append(target,next,"assistant","late answer");
  const foreign=assistant.append({id:fixture.other},undefined,"user","private");
  for (const stale of [previous,chosen(first),{...previous,id:foreign}]) {
    expect(()=>place(chosen(first),stale)).toThrow();
    expect(chosen(first).settled).toBe(false);
  }
  assistant.update({...target,thread:next,archived:true});
  expect(()=>place(chosen(first),chosen(next))).toThrow();
  expect(chosen(first).settled).toBe(false);
  expect(chosen(busy.thread).activity).toBe("running");
  expect(place(chosen(busy.thread),chosen(first))).toEqual([first]);
  expect(chosen(busy.thread).settled).toBe(false);
  expect(chosen(first).settled).toBe(true);
});

test("worker placement has a single source of truth across the inbox and the chat shelf",()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...initial,paused:false});
  const target={scope:"agent",id:agent} as const;
  const task=tasks.assign({agent,prompt:"work"});
  tasks.finish(tasks.claim()!,{body:"reply"});
  const row=()=>assistant.conversations(target).threads[0]!;
  const initialMark=placementMarks([row()]);
  expect(row().settled).toBe(true);
  assistant.placeThreads({...target,threads:initialMark,settled:false});
  expect(row().worker?.placement).toBe("continued");
  expect(()=>assistant.placeThreads({...target,threads:initialMark,settled:true})).toThrow();
  const current=row().worker!;
  tasks.moveWorker({...current,agent,settled:true});
  expect(row().settled).toBe(true);
  tasks.reply({id:task,agent,revision:current.revision,action:"followUp",prompt:"again"});
  expect(row().activity).toBe("pending");
  expect(assistant.placeThreads({...target,threads:initialMark,settled:true})).toEqual([]);
  expect(row().settled).toBe(false);
});

test("selection anchors never cross sections, support reversed ranges and skip busy or archived rows",()=>{
  const rows:Thread[]=Array.from({length:5},(_,index)=>({id:String(index),title:"Title",archived:false}));
  rows[2]!.activity="running";
  const meta={metaKey:true,shiftKey:false};
  const shift={metaKey:false,shiftKey:true};
  const chosen=extendSelection(undefined,"chat",rows,"4",meta);
  const range=extendSelection(chosen,"chat",rows,"1",shift);
  expect([...range!.ids]).toEqual(["1","2","3","4"]);
  expect(placementMarks(rows.filter(row=>range!.ids.has(row.id))).map(row=>row.id)).toEqual(["1","3","4"]);
  expect([...extendSelection(range,"chat",rows,"3",meta)!.ids]).toEqual(["1","2","4"]);
  expect([...extendSelection(range,"settled",rows,"0",shift)!.ids]).toEqual(["0"]);
  expect(extendSelection(range,"archived",rows,"2",meta)).toBeUndefined();
  expect(placementMarks([{...rows[0]!,archived:true}])).toEqual([]);
});

test("opening a v39 profile preserves readable archived history and makes existing chats active",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","old");
  assistant.update({...personal,thread,archived:true});
  assistant.append(personal,undefined,"user","active");
  fixture.store.close();
  const database=new Database(join(fixture.root,databaseName));
  database.exec("ALTER TABLE threads DROP COLUMN restored; ALTER TABLE threads DROP COLUMN settled; PRAGMA user_version=39");
  database.close();
  fixture.store=new Store(fixture.root);
  const page=fixture.store.assistant.conversations(personal,thread);
  expect(page.threads.map(row=>[row.archived,row.settled])).toEqual([[false,false],[true,false]]);
  expect(page.messages[0]?.body).toBe("old");
});
