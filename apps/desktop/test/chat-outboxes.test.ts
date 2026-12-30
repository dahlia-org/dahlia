import { expect, test } from "bun:test";
import type { DeliveryState } from "../src/main/outbox-actions";
import type { ChatAddress, OutboxCommand, WaitingQuestion } from "../src/contract/chat-queue";
import { ChatOutboxes } from "../src/main/chat-outboxes";
import { ChatCapacityError } from "../src/main/assistant-runs";

const target:ChatAddress={id:"",scope:"personal",thread:"one"};
const expected={provider:"test",model:"fixture"};
const item=(prompt:string,address=target):WaitingQuestion=>({id:prompt,request:{...address,prompt,expected}});
const flush=()=>Bun.sleep(0);

function setup(serviceSignal?:(host:string,name:string)=>AbortSignal) {
  const sent:string[]=[];
  const data:DeliveryState={selected:{id:"one",title:"Test",archived:false},running:true};
  const api={
    sendChat:async ({prompt}:{prompt:string})=>{sent.push(prompt);return "one";},
    steerChat:async ({prompt}:{prompt:string})=>{sent.push(`steer:${prompt}`);return true;},
    learn:async ()=>({name:"skill",description:"demo",instructions:"content",revision:0}),
    compactChat:async ()=>"unchanged" as const,
  };
  const box=new ChatOutboxes(api,()=>data,()=>{},serviceSignal);
  const change=(command:OutboxCommand)=>box.requests.changeOutbox({...target,command});
  const read=()=>box.requests.chatOutbox(target);
  const wake=()=>box.wake({kind:"conversation",target});
  return {data,sent,api,box,change,read,wake};
}

test("service reauthentication holds only the affected queued question through retry",async()=>{
  let controller=new AbortController();
  const {data,sent,change,read,wake}=setup(()=>controller.signal);
  data.accountRevision=1;
  for (const prompt of ["plain","external"]) {
    const question=item(prompt);
    question.request.expected={...expected,accountRevision:1};
    if (prompt==="external") question.request.external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};
    await change({action:"add",item:question});
  }
  controller.abort();
  controller=new AbortController();
  data.running=false;
  wake();
  await flush();
  expect(sent).toEqual(["plain"]);
  expect((await read()).queue.error).toContain("接続");
  await change({action:"reconfirm",id:"external",accountRevision:1});
  await flush();
  expect(sent).toEqual(["plain","external"]);
});

test("a changed account holds each queued question until that item is confirmed against the latest connection",async()=>{
  const {data,sent,change,read,wake}=setup();
  data.accountRevision=1;
  for (const prompt of ["first","second"]) {
    const question=item(prompt);
    question.request.expected={...expected,accountRevision:1};
    await change({action:"add",item:question});
  }
  data.accountRevision=2;
  data.running=false;
  wake();
  await flush();
  expect((await read()).queue.error).toContain("接続");
  await change({action:"retry",id:"first"});
  await flush();
  expect(sent).toEqual([]);
  data.accountRevision=3;
  expect(()=>change({action:"reconfirm",id:"first",accountRevision:2})).toThrow();
  expect(()=>change({action:"reconfirm",id:"second",accountRevision:3})).toThrow();
  await change({action:"reconfirm",id:"first",accountRevision:3});
  await flush();
  expect(sent).toEqual(["first"]);
  expect((await read()).queue.error).toContain("接続");
  await change({action:"skip",id:"second"});
  expect((await read()).queue.items).toBeEmpty();
});

test("the app, not a mounted chat, drains each waiting question once in order",async ()=>{
  const {data,sent,api,box,change,read,wake}=setup();
  const held=Promise.withResolvers<string>();
  api.sendChat=async ({prompt})=>{sent.push(prompt);return held.promise;};
  await change({action:"add",item:item("first")});
  await change({action:"add",item:item("second")});
  expect(box.pending).toBe(true);
  expect([...box.pendingThreads(target)]).toEqual(["one"]);
  expect(box.pendingThreads({scope:"agent",id:"one"}).size).toBe(0);
  expect(sent).toEqual([]);
  data.running=false;
  wake();wake();
  await flush();
  expect(sent).toEqual(["first"]);
  expect((await read()).queue.sending).toBe("first");
  expect(()=>change({action:"remove",id:"first"})).toThrow();
  await change({action:"pause"});
  held.resolve("one");
  await flush();
  expect((await read()).queue.items.map(row=>row.id)).toEqual(["second"]);
  await change({action:"resume"});
  await flush();
  expect(sent).toEqual(["first","second"]);
  expect(box.pending).toBe(false);
  expect(box.pendingThreads(target).size).toBe(0);
});

test("a full group holds the queue until a sibling finishes, without requiring a manual retry",async()=>{
  const {data,change,read,sent,wake}=setup();
  data.running=false;
  data.atCapacity=true;
  await change({action:"add",item:item("waiting")});
  await flush();
  expect(sent).toBeEmpty();
  expect((await read()).queue.error).toBeUndefined();
  data.atCapacity=false;
  wake();wake();
  await flush();
  expect(sent).toEqual(["waiting"]);
});

test("a sibling claiming the final slot during model validation leaves the unsent item queued",async()=>{
  const {data,change,read,sent,wake,api}=setup();
  const accepted=api.sendChat;
  api.sendChat=async()=>{
    data.atCapacity=true;
    throw new ChatCapacityError();
  };
  data.running=false;
  await change({action:"add",item:item("late")});
  await flush();
  expect((await read()).queue).toMatchObject({items:[{id:"late"}],sending:undefined});
  expect((await read()).queue.error).toBeUndefined();
  api.sendChat=accepted;
  data.atCapacity=false;
  wake();
  await flush();
  expect(sent).toEqual(["late"]);
});

test("only the requested thread can accept a queued item and edits cannot grant new references",async ()=>{
  const {box,change,read,data,sent,wake}=setup();
  expect(()=>change({action:"add",item:item("wrong",{...target,thread:"two"})})).toThrow();
  expect(()=>change({action:"add",item:item("wrong",{...target,scope:"agent",id:"someone"})})).toThrow();
  await change({action:"add",item:item("first")});
  expect((await box.requests.chatOutbox({...target,thread:"two"})).queue.items).toBeEmpty();
  await change({action:"edit",id:"first"});
  const {token}=(await read()).queue.editing!;
  data.running=false;
  wake();
  await flush();
  expect(sent).toBeEmpty();
  expect(()=>change({action:"save",id:"first",token,prompt:"/learn",references:undefined})).toThrow();
  data.running=true;
  await change({action:"save",id:"first",token,prompt:"edited",references:[{id:"other",kind:"summary",digest:"bad"}]});
  expect((await read()).queue.items[0].request.references).toBeUndefined();
  data.running=false;
  box.shutdown();
  wake();
  await flush();
  expect(sent).toBeEmpty();
});

test("a rejected request holds the queue across windows until explicit retry or skip",async ()=>{
  const {change,read,data,api,sent,wake}=setup();
  await change({action:"add",item:item("first")});
  await change({action:"add",item:item("second")});
  const original=api.sendChat;
  api.sendChat=async ()=>{throw new Error("not accepted");};
  data.running=false;
  wake();
  await flush();
  api.sendChat=original;
  wake();
  await flush();
  expect((await read()).queue.error).toContain("not accepted");
  expect(sent).toBeEmpty();
  expect(()=>change({action:"retry",id:"second"})).toThrow();
  await change({action:"skip",id:"first"});
  await flush();
  expect(sent).toEqual(["second"]);
});

test("a queue edit survives a new reader, but cancel restores the original and invalidates stale writes",async()=>{
  const {change,read,data,wake,sent}=setup();
  const original=item("first");
  original.request.references=[{kind:"summary",id:"meeting",digest:"verified"}];
  await change({action:"add",item:original});
  await change({action:"edit",id:"first"});
  const editing=(await read()).queue.editing!;
  const draft={...editing,prompt:"uncommitted",references:[]};
  await change({action:"draft",...draft});
  data.running=false;
  wake();
  await flush();
  expect(sent).toBeEmpty();
  const current=(await read()).queue;
  expect(current.editing?.prompt).toBe("uncommitted");
  expect(current.editing?.references).toBeUndefined();
  expect(current.items[0].request).toMatchObject(original.request);
  data.running=true;
  await change({action:"cancel",id:"first",token:editing.token});
  await change({action:"edit",id:"first"});
  expect(()=>change({action:"draft",...draft})).toThrow();
  expect(()=>change({action:"save",...draft})).toThrow();
  const replacement=(await read()).queue.editing!;
  expect(replacement.prompt).toBe("first");
  expect(replacement.references).toEqual(original.request.references);
  await change({action:"save",...replacement,prompt:"committed"});
  data.running=false;
  wake();
  await flush();
  expect(sent).toEqual(["committed"]);
});

test("an outbox snapshot never transfers JPEG data and removed image groups cannot be reused",async()=>{
  const {change,read,box}=setup();
  const question=item("photo");
  const large=Buffer.alloc(1024*1024,42).toString("base64");
  question.request.images={...expected,jpegs:[large,"YWJj"]};
  await change({action:"add",item:question});
  const before=await read();
  expect(JSON.stringify(before).length).toBeLessThan(512);
  const {group,count}=before.queue.items[0].request.images!;
  expect(count).toBe(2);
  const image={...target,group,item:question.id,index:0};
  expect((await box.requests.outboxImage(image)).length).toBe(large.length);
  expect(()=>box.requests.outboxImage({...image,thread:"two"})).toThrow();
  expect(()=>box.requests.outboxImage({...image,index:2})).toThrow();
  await change({action:"pause"});
  expect((await read()).queue.items[0].request.images?.group).toBe(group);
  const remove={action:"removeImage",id:question.id,group,index:0} as const;
  await change(remove);
  expect(()=>box.requests.outboxImage(image)).toThrow();
  expect(()=>change(remove)).toThrow();
  const next=(await read()).queue.items[0].request.images!;
  expect(await box.requests.outboxImage({...image,group:next.group})).toBe("YWJj");
  await change({action:"remove",id:question.id});
  expect(()=>box.requests.outboxImage({...image,group:next.group})).toThrow();
});

test("a stale steer becomes a normal follow-up, proposals hold later questions until reviewed",async ()=>{
  const {change,read,data,sent,wake}=setup();
  data.steerAttempt="live";
  await change({action:"add",item:item("first"),attempt:"old"});
  await change({action:"add",item:item("second"),attempt:"live"});
  await flush();
  expect(sent).toEqual(["steer:second"]);
  await change({action:"add",item:item("/learn")});
  await change({action:"add",item:item("third")});
  data.running=false;
  wake();
  await flush();
  expect((await read()).proposal?.name).toBe("skill");
  expect(sent).toEqual(["steer:second","first"]);
  await change({action:"finishProposal"});
  await flush();
  expect(sent).toEqual(["steer:second","first","third"]);
});
