import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import type { ToolAccess } from "../src/contract/provider";
import { trackChatTools } from "../src/main/chat-operations";
import { operationOutcome } from "../src/main/operation-summary";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={scope:"personal",id:""} as const;

test("personal replies include elapsed time without tool calls after reopening",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const input=assistant.acceptQuestion({...personal,prompt:"Start"},{});
  assistant.finishQuestion(personal,input,"Reply");
  const page=fixture.reopen().assistant.conversationDetail(personal,input.thread);
  expect(page.messages.at(-1)?.work).toEqual([{attempt:input.attempt,status:"answered",duration:expect.any(Number),count:0}]);
});

test("restart retains completed notice actions, interrupts outstanding work and drops empty attempts",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const destination=assistant.turns.open(assistant.saveAgent(initial));
  const {thread}=destination;
  assistant.turns.beginWork(destination,"empty",1000);
  assistant.turns.beginWork(destination,"busy",2000);
  const run={thread,attempt:"busy"};
  assistant.work.startOperation(run,"inbox_read")!("completed");
  assistant.work.startOperation(run,"event_close");
  expect(assistant.work.notices(thread).items).toBeEmpty();
  const {work}=fixture.reopen().assistant;
  expect(work.notices(thread).items).toEqual([{attempt:"busy",started:2000,count:2,status:"interrupted"}]);
  expect(work.page(thread,"busy").items.map(item=>item.status)).toEqual(["completed","interrupted"]);
  expect(work.startOperation(run,"event_close")).toBeUndefined();
});

test("notice history pages only within the requested agent conversation",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent(initial);
  const destination=assistant.turns.open(id);
  const address={id,scope:"agent",thread:destination.thread} as const;
  for (let index=0;index<14;index++) {
    const attempt=String(index);
    assistant.turns.beginWork(destination,attempt,1000);
    if (index<13) assistant.work.startOperation({thread:address.thread,attempt},"inbox_read")!("declined");
    assistant.turns.endWork(destination,attempt,"failed");
  }
  const api=assistantRequests(fixture.store,async()=>"unused");
  const latest=(await api.conversations(address)).noticeWork!;
  expect(latest.items).toHaveLength(12);
  expect(latest.items[0]?.attempt).toBe("12");
  expect(latest.next).toBe("1");
  const older=await api.noticeWorkPage({...address,before:latest.next!});
  expect(older.items.map(item=>item.attempt)).toEqual(["0"]);
  expect(older.next).toBeUndefined();
  const other=assistant.turns.open(assistant.saveAgent({...initial,name:"Other"}));
  expect(()=>api.noticeWorkPage({...address,id:other.agent,thread:other.thread,before:latest.next!})).toThrow();
  expect(()=>api.noticeWorkPage({...address,id:other.agent,before:latest.next!})).toThrow();
});

test("thinking and tools are ordered before a reply and stay out of text, model input, references and search",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const grant=Promise.withResolvers<ToolAccess>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async({tools},_signal,delta)=>{
    grant.resolve(tools!);
    delta?.thinking?.(true);
    delta?.thinking?.(false,"Step preview");
    delta?.("not saved");
    return reply.promise;
  });
  const thread=await api.sendChat({...personal,prompt:"Question"});
  const address={...personal,thread};
  const tools=await grant.promise;
  expect(typeof tools.execute("dahlia_guide",{topic:"summaries"})).toBe("string");
  const progress=await api.chatProgress(address);
  expect(progress).toMatchObject({text:"not saved",work:{count:2,revision:4}});
  const attempt=progress!.attempt;
  const details=await api.chatOperations({...address,attempt});
  expect(details.items[0]).toEqual({position:expect.any(Number),started:expect.any(Number),name:":thinking",status:"completed",excerpt:"Step preview",truncated:false});
  expect(details.items[1]).toMatchObject({name:"dahlia_guide",status:"completed",input:{topic:"summaries"},truncated:true});
  expect(details.items[1]!.excerpt).toHaveLength(600);
  expect((await api.conversations(address)).messages).toHaveLength(1);
  reply.resolve("Answer");
  await Bun.sleep(0);
  const page=await api.conversations(address);
  expect(page.messages.map(item=>item.body)).toEqual(["Question","Answer"]);
  expect(page.messages[1]?.work).toEqual([{attempt,status:"answered",count:2,duration:expect.any(Number)}]);
  expect(JSON.stringify(page.messages)).not.toContain("summaries");
  expect((await api.chatOperations({...address,attempt}))).toEqual(details);
  expect((await api.conversations(address)).visibleReply).toEqual({index:1,attempt});
  const other=store.assistant.append(personal,undefined,"user","Other");
  expect((await api.chatOperations({...personal,thread:other,attempt})).items).toBeEmpty();
  expect(()=>api.chatOperations({id:fixture.id,thread,attempt})).toThrow();
  expect(()=>api.chatOperations({...address,attempt,before:0})).toThrow();
  const {assistant}=fixture.reopen();
  expect(assistant.work.page(thread,attempt)).toEqual(details);
  expect(assistant.conversationDetail(personal,thread).messages).toEqual(page.messages);
  for (const source of [assistant.modelHistory(personal,thread),assistant.chatContext(personal,thread),assistant.threadReference(thread)]) {
    expect(JSON.stringify(source)).not.toMatch(/work|:thinking|Step preview|summaries|dahlia_guide|not saved/);
  }
  expect((await assistant.searchChats({query:"dahlia_guide"})).items).toBeEmpty();
});

test("a pending decision is not a successful operation and denial does not persist the proposal",async()=>{
  using fixture=new LibraryFixture();
  const {api,thread,target,tools,review,decide,finish}=await conversation(fixture.store);
  const address={thread,...target};
  const pending=tools.execute("remind",{at:"2099-02-03T21:00:00+09:00",note:"Private follow-up"});
  const request=await review();
  expect(request).toMatchObject({kind:"reminders",action:"create"});
  const live=await api.chatProgress(address);
  expect(live?.work).toEqual({count:1,revision:1});
  const query={...address,attempt:live!.attempt};
  const running=(await api.chatOperations(query)).items[0]!;
  expect(running).toMatchObject({status:"running",started:expect.any(Number)});
  await decide(request!.id,false);
  expect(JSON.parse(await pending).success).toBeFalse();
  expect((await api.chatProgress(address))?.work).toEqual({count:1,revision:2});
  await finish();
  expect((await api.chatOperations(query)).items).toEqual([{position:running.position,started:running.started,status:"declined",name:"remind"}]);
  expect((await api.conversations(address)).messages.at(-1)?.work?.[0]).toMatchObject({count:1,status:"answered"});
});

test("a failed attempt, its retry, a cancellation and an interrupted operation cannot share results",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const first=assistant.acceptQuestion({...personal,prompt:"Original"},{manual:true});
  const {thread}=first;
  const late=assistant.work.startOperation(first,"thread_read")!;
  assistant.failQuestion(first,false,false);
  const retry=assistant.conversationDetail(personal,thread).failure!.retry!;
  const second=assistant.acceptQuestion({...personal,thread,prompt:"Original"},{manual:true,retry});
  expect(late("completed")).toBeFalse();
  expect(assistant.work.startOperation(first,"thread_list")).toBeUndefined();
  assistant.work.startOperation(second,"thread_list")!("completed");
  assistant.acceptInstruction({...personal,thread,prompt:"Details"},second);
  assistant.finishQuestion(personal,second,"Answer");
  const stopped=assistant.acceptQuestion({...personal,thread,prompt:"Stop"},{manual:true});
  assistant.work.startOperation(stopped,"query_meetings");
  assistant.failQuestion(stopped,true,true);
  const last=assistant.acceptQuestion({...personal,thread,prompt:"Crash"},{manual:true});
  assistant.work.startOperation(last,"get_meetings");
  const restored=fixture.reopen().assistant;
  const {messages}=restored.conversationDetail(personal,thread);
  expect(messages.map(item=>item.work?.[0]?.status)).toEqual(["failed",undefined,"answered","cancelled","interrupted"]);
  expect(messages[4]?.work?.[0]?.duration).toBeUndefined();
  for (const attempt of [first,stopped,last]) expect(restored.work.page(thread,attempt.attempt).items[0]?.status).toBe("interrupted");
  expect(restored.work.page(thread,second.attempt).items).toMatchObject([{name:"thread_list",status:"completed"}]);
});

test("replacing an active attempt stops tracking it and a stale answer cannot consume its replacement",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const first=assistant.acceptQuestion({...personal,prompt:"First"},{});
  const {thread}=first;
  const late=assistant.work.startOperation(first,"query_meetings")!;
  const second=assistant.acceptQuestion({...personal,thread,prompt:"Second"},{});
  expect(late("completed")).toBeFalse();
  expect(()=>assistant.finishQuestion(personal,first,"Stale")).toThrow();
  assistant.finishQuestion(personal,second,"Current");
  expect(assistant.conversationDetail(personal,thread).messages.map(item=>item.body)).toEqual(["First","Second","Current"]);
  expect(assistant.work.page(thread,first.attempt).items[0]?.status).toBe("interrupted");
});

test("operations page independently of messages and timing requires the start on the visible page",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const target={scope:"agent",id:assistant.saveAgent(initial)} as const;
  const question=assistant.acceptQuestion({...target,prompt:"Question"},{});
  const {thread,attempt}=question;
  for (let index=0;index<13;index++) assistant.work.startOperation(question,"query_projects")!("completed");
  const initialPage=assistant.work.page(thread,attempt);
  for (let index=0;index<12;index++) assistant.work.startOperation(question,"query_projects")!("completed");
  assistant.finishQuestion(target,question,"Answer");
  const page=assistant.conversationDetail(target,thread);
  expect(page.messages[1]?.work).toEqual([{attempt,status:"answered",count:25,duration:expect.any(Number)}]);
  const newest=assistant.work.page(thread,attempt);
  const middle=assistant.work.page(thread,attempt,newest.before);
  const oldest=assistant.work.page(thread,attempt,middle.before);
  expect([oldest,middle,newest].map(item=>item.items.length)).toEqual([1,12,12]);
  expect(oldest.before).toBeUndefined();
  expect(assistant.work.page(thread,attempt,initialPage.before).nextBefore).toBe(middle.items.at(-1)!.position+1);
  expect(assistant.work.page(thread,attempt,oldest.nextBefore)).toEqual(middle);
  expect(assistant.work.page(thread,attempt,middle.nextBefore)).toEqual(newest);
  expect(newest.nextBefore).toBeUndefined();
  expect([oldest,middle,newest].flatMap(item=>item.items.map(row=>row.position))).toEqual(Array.from({length:25},(_,index)=>index+1));
  for (let index=0;index<39;index++) assistant.append(target,thread,"user",String(index));
  const latest=assistant.conversationDetail(target,thread);
  expect(latest.messages).toHaveLength(40);
  expect(latest.messages[0]?.work).toEqual([{attempt,status:"answered",count:25}]);
  const plain=assistant.acceptQuestion({...target,thread,prompt:"Start"},{});
  assistant.finishQuestion(target,plain,"Reply");
  expect(assistant.conversationDetail(target,thread).messages.at(-1)?.work?.[0]).toMatchObject({duration:expect.any(Number),count:0});
});

test("only safe tool metadata survives; observing does not change sync calls, promises or exceptions",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const question=assistant.acceptQuestion({...personal,prompt:"Details"},{});
  const {thread,attempt}=question;
  const secret="confidential";
  const args={query:secret,limit:2,mode:secret,topic:secret};
  const returned=JSON.stringify({success:true,meetings:[{title:secret}],status:secret,delivery:secret});
  const later=Promise.withResolvers<string>();
  const error=new Error(secret);
  const execute=trackChatTools(assistant.work,thread,question,{
    definitions:["query_meetings","thread_read","delegate_task"].map(name=>({name,description:"",inputSchema:{}})),
    execute(name,value){
      expect(value).toBe(args);
      if (name==="query_meetings") return returned;
      if (name==="thread_read") return later.promise;
      throw error;
    },
  },new AbortController().signal).execute;
  expect(execute("query_meetings",args)).toBe(returned);
  expect(execute("thread_read",args)).toBe(later.promise);
  expect(()=>execute("delegate_task",args)).toThrow(error);
  expect(()=>execute(secret,args)).toThrow(error);
  later.reject(error);
  await expect(later.promise).rejects.toBe(error);
  const {items}=assistant.work.page(thread,attempt);
  expect(items.map(item=>item.status)).toEqual(["completed","failed","failed"]);
  expect(items[0]).toMatchObject({input:{limit:2},output:{meetings:1}});
  expect(JSON.stringify(items)).not.toContain(secret);
  expect(operationOutcome("settings_set",'{"applied":[],"conflicts":[{"label":"private"}]}')).toEqual({status:"failed",output:{applied:0,conflicts:1}});
  expect(operationOutcome("calendar_event_get",'{"success":false,"error":"private"}')).toEqual({status:"failed"});
  expect(operationOutcome("settings_set",'{"success":false,"error":"Declined. Do not retry."}')).toEqual({status:"failed"});
  expect(operationOutcome("thread_send",'{"delivery":"queued","message":"private"}')).toEqual({status:"completed",output:{delivery:"queued"}});
});

test("v69 history has no invented actions or elapsed time after migration",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const target={scope:"agent",id:assistant.saveAgent(initial)} as const;
  const input=assistant.acceptQuestion({...target,prompt:"Start"},{});
  assistant.finishQuestion(target,input,"Old answer");
  fixture.store.close();
  const database=new Database(join(fixture.root,databaseName));
  try { database.exec("DROP TABLE chat_operations; DROP TABLE chat_work; PRAGMA user_version=69"); }
  finally { database.close(); }
  fixture.store=new Store(fixture.root);
  const page=fixture.store.assistant.conversationDetail(target,input.thread);
  expect(page.messages.map(item=>item.body)).toEqual(["Start","Old answer"]);
  expect(page.messages[1]?.work).toBeUndefined();
  expect(page.visibleReply?.attempt).toBe(input.attempt);
});
