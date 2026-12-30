import { expect, test } from "bun:test";
import type { Completion, Delta } from "../src/contract/provider";
import { ChatOutboxes } from "../src/main/chat-outboxes";
import { initial } from "./fixtures/agent-conversation";
import { assistantService, automaticModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { choice, pendingTurn } from "./fixtures/agent-turns";

const greeting={...automaticModel.unattended.choice,accountRevision:1};
const bot={...initial,...automaticModel};

test.each(["answered","failed","cancelled","changed","restart"] as const)("greeting thinking survives %s without inventing user messages",async outcome=>{
  using fixture=new LibraryFixture();
  const reply=Promise.withResolvers<string>();
  let delta:Delta|undefined;
  const {service}=assistantService(fixture.store,async(input,signal,progress)=>{
    input.beforeSend?.();
    delta=progress;
    signal.addEventListener("abort",()=>reply.reject(new Error("Aborted")),{once:true});
    return reply.promise;
  });
  const api=service.requests(()=>{});
  const id=await api.saveAgent({...bot,greeting:{provider:"fixture",model:"mock"}});
  const target={id,scope:"agent"} as const;
  const state=await api.conversations(target);
  const address={...target,thread:state.activeThread!};
  const attempt=state.runId!;
  delta?.thinking?.(true);
  expect((await api.chatProgress(address))?.work).toEqual({count:1,revision:1});
  const query={...address,attempt};
  expect((await api.chatOperations(query)).items).toMatchObject([{name:":thinking",status:"running"}]);
  if (outcome==="answered") {
    delta?.thinking?.(false,"Greeting preview");
    reply.resolve("Hello");
  } else if (outcome==="failed") reply.reject(new Error("Offline"));
  else if (outcome==="cancelled") await api.interrupt({...address,runId:attempt});
  else if (outcome==="changed") {
    fixture.store.assistant.saveAgent({...fixture.store.assistant.agent(id),soul:"Changed"});
    service.agentTurns.recheck();
  } else {
    fixture.reopen();
    reply.resolve("Late greeting");
  }
  await Bun.sleep(0);
  delta?.thinking?.(false,"Stale preview");
  delta?.thinking?.(true);
  const reopened=fixture.reopen();
  const operations=reopened.assistant.work.page(address.thread,attempt).items;
  expect(operations).toHaveLength(1);
  expect(operations[0]).toMatchObject({name:":thinking",status:outcome==="answered" ? "completed" : "interrupted"});
  if (outcome==="answered") expect(operations[0]?.excerpt).toBe("Greeting preview");
  else expect(operations[0]?.excerpt).toBeUndefined();
  const detail=reopened.assistant.conversations(target,address.thread);
  expect(detail.messages.map(message=>message.role)).toEqual(outcome==="answered" ? ["assistant"] : []);
  const work=outcome==="answered" ? detail.messages[0]?.work : detail.noticeWork?.items;
  expect(work).toMatchObject([{attempt,status:outcome==="answered" ? "answered" : outcome==="failed" ? "failed" : outcome==="restart" ? "interrupted" : "cancelled",count:1}]);
});

async function reserve(fixture:LibraryFixture) {
  const turn=pendingTurn(fixture.store);
  turn.available(false);
  const id=await turn.api.saveAgent({...bot,greeting});
  const thread=fixture.store.assistant.turns.currentThread(id);
  const address={id,scope:"agent",thread} as const;
  expect(thread).not.toBe("");
  expect(await turn.api.conversations(address)).toMatchObject({greetingStatus:"pending",running:false,messages:[]});
  expect(turn.requests).toBeEmpty();
  return {...turn,address};
}

test("a recording delays a greeting across restart and only one tick can start it",async()=>{
  using fixture=new LibraryFixture();
  const {address,service,requests}=await reserve(fixture);
  await service.agentTurns.tick();
  expect(requests).toBeEmpty();
  const resumed=pendingTurn(fixture.reopen());
  expect((await resumed.api.conversations(address)).greetingStatus).toBe("pending");
  const sending=resumed.service.agentTurns.tick();
  await resumed.service.agentTurns.tick();
  expect(resumed.requests).toHaveLength(1);
  expect(fixture.store.assistant.turns.greeting()).toBeNull();
  expect(await resumed.api.conversations(address)).toMatchObject({agentTurn:"greeting",running:true});
  resumed.reply.resolve("Welcome back");
  await sending;
  const next=pendingTurn(fixture.reopen());
  await next.service.agentTurns.tick();
  expect(next.requests).toBeEmpty();
  expect((await next.api.conversations(address)).messages).toMatchObject([{body:"Welcome back",agentTurn:"greeting"}]);
});

test("canceling an introduction requires the matching agent and conversation and survives restart",async()=>{
  using fixture=new LibraryFixture();
  const {api,address}=await reserve(fixture);
  await api.cancelGreeting({...address,thread:crypto.randomUUID()});
  await api.cancelGreeting({...address,id:crypto.randomUUID()});
  expect((await api.conversations(address)).greetingStatus).toBe("pending");
  await api.cancelGreeting(address);
  expect((await api.conversations(address)).greetingStatus).toBeUndefined();
  const resumed=pendingTurn(fixture.reopen());
  await resumed.service.agentTurns.tick();
  expect(resumed.requests).toBeEmpty();
  expect((await resumed.api.conversations(address)).messages).toBeEmpty();
});

test.each(["current","new"])("asking first in the %s conversation cancels only after saving the question",async place=>{
  using fixture=new LibraryFixture();
  const {address,available,service,requests}=await reserve(fixture);
  const {assistant}=fixture.store;
  expect(()=>assistant.append(address,crypto.randomUUID(),"user","Rejected")).toThrow();
  expect(assistant.turns.greeting(address.id)?.thread).toBe(address.thread);
  const thread=assistant.append(address,place==="new" ? undefined : address.thread,"user","Plan");
  expect(assistant.turns.greeting()).toBeNull();
  available(true);
  await service.agentTurns.tick();
  expect(requests).toBeEmpty();
  expect(fixture.reopen().assistant.conversations(address,thread).messages).toMatchObject([{role:"user",body:"Plan"}]);
});

test.each(["connection","model","effort","agent","thread"])("changing %s cancels the pending greeting without silently changing its destination",async change=>{
  using fixture=new LibraryFixture();
  const {address,provider,api,available,service,requests,reply}=await reserve(fixture);
  const {assistant}=fixture.store;
  if (change==="connection") provider.connectionId="other";
  if (change==="model") assistant.saveModels(address.id,{unattended:{expected:greeting,choice}});
  if (change==="effort") assistant.saveModels(address.id,{unattended:{expected:greeting,choice:{...greeting,thinking:"high"}}});
  if (change==="agent") {
    await api.saveAgent({...assistant.agent(address.id),name:"Changed"});
    expect(assistant.thread(address,address.thread)?.title).toBe("Changed");
  }
  if (change==="thread") assistant.append(address,undefined,"assistant","Other conversation");
  available(true);
  reply.resolve("Unexpected");
  await service.agentTurns.tick();
  expect(requests).toBeEmpty();
  expect((await api.conversations(address)).greetingStatus).toBe("changed");
  expect(fixture.reopen().assistant.turns.greeting()).toBeNull();
});

test("a session-only connection cannot inherit a pending greeting on restart",async()=>{
  using fixture=new LibraryFixture();
  const first=pendingTurn(fixture.store,null);
  first.available(false);
  const id=await first.api.saveAgent({...bot,greeting});
  const second=pendingTurn(fixture.reopen(),null);
  second.reply.resolve("Unexpected");
  await second.service.agentTurns.tick();
  expect(second.requests).toBeEmpty();
  expect(fixture.store.assistant.turns.greeting(id)).toBeNull();
});

test("another reply delays the next introduction; a new recording blocks the final send check",async()=>{
  using fixture=new LibraryFixture();
  const {api,service,available,requests,reply}=pendingTurn(fixture.store);
  await api.saveAgent({...bot,greeting});
  const id=await api.saveAgent({...bot,name:"Second",greeting});
  expect(requests).toHaveLength(1);
  expect(fixture.store.assistant.turns.greeting()?.agent).toBe(id);
  available(false);
  expect(()=>requests[0]!.beforeSend?.()).toThrow("録音");
  reply.resolve("First");
  await Bun.sleep(0);
  await service.agentTurns.tick();
  expect(requests).toHaveLength(1);
  available(true);
  await service.agentTurns.tick();
  expect(requests).toHaveLength(2);
  expect(JSON.parse(requests[1]!.prompt).name).toBe("Second");
});

test("a new paused agent can introduce itself once without tools, memory, task settings or fake user messages",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {service,api,requests,reply}=pendingTurn(store);
  expect(await api.agentModels({})).toMatchObject({accountRevision:1,unattended:null});
  const id=await api.saveAgent({...initial,greeting:{...choice,accountRevision:1},memory:initial.memory+"\nPrivate fact",unattended:{expected:null,choice}});
  const target={id,scope:"agent"} as const;
  const state=await api.conversations(target);
  const thread=state.activeThread!;
  expect(state).toMatchObject({running:true,agentTurn:"greeting",agentTurnModel:choice});
  expect(state.steerAttempt).toBeUndefined();
  expect(requests).toHaveLength(1);
  const request=requests[0]!;
  expect(JSON.parse(request.prompt)).toEqual({name:initial.name,role:initial.soul});
  expect(request.system).toContain("Start this conversation in English");
  expect(request.system).not.toContain("Private fact");
  expect([request.tools,request.external,request.cwd,request.registerReviewer]).toEqual([undefined,undefined,undefined,undefined]);
  reply.resolve("Hello");
  await Bun.sleep(0);
  expect(service.busy).toBe(false);
  const reopened=fixture.reopen();
  const detail=reopened.assistant.conversations(target,thread);
  expect(detail.messages).toMatchObject([{role:"assistant",body:"Hello",agentTurn:"greeting"}]);
  expect(detail.visibleReply?.attempt).toBe(state.runId);
  expect(reopened.assistant.memoryReview(Date.now()+1000)).toBeFalsy();
  expect(reopened.assistant.agent(id).paused).toBe(true);
});

test("the greeting is opt-in and a stale destination or invalid creation cannot send anything",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {api,requests,provider}=pendingTurn(store);
  const id=await api.saveAgent(initial);
  expect(()=>api.saveAgent({...store.assistant.agent(id),greeting})).toThrow("送信先");
  expect(()=>api.saveAgent({...bot,greeting:{...greeting,model:"other"}})).toThrow("送信先");
  await expect(api.saveAgent({...bot,greeting,name:""})).rejects.toThrow("名前");
  const saving=api.saveAgent({...bot,greeting});
  provider.accountRevision++;
  await expect(saving).rejects.toThrow("接続");
  expect(store.assistant.agents()).toHaveLength(1);
  expect(store.assistant.turns.greeting()).toBeNull();
  expect(requests).toBeEmpty();
});

test.each(["failure","stop","change"])("greeting %s leaves the chat available and does not retry automatically",async reason=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {service,api,requests,reply,provider}=pendingTurn(store);
  const id=await api.saveAgent({...bot,greeting,soul:""});
  const target={id,scope:"agent"} as const;
  const {activeThread:thread,runId}=await api.conversations(target);
  expect(requests[0]!.system).toContain("Start this conversation in English");
  expect(JSON.parse(requests[0]!.prompt).role).toBe("");
  if (reason==="failure") reply.reject(new Error("Offline"));
  if (reason==="stop") await api.interrupt({...target,thread:thread!,runId:runId!});
  if (reason==="change") {
    provider.accountRevision++;
    service.agentTurns.recheck();
    expect(()=>requests[0]!.beforeSend?.()).toThrow();
  }
  await Bun.sleep(0);
  await service.agentTurns.tick();
  const state=await api.conversations({...target,thread});
  expect(state.running).toBe(false);
  expect(state.messages).toBeEmpty();
  expect(state.greetingStatus).toBe(reason==="failure" ? "failed" : undefined);
  expect(requests).toHaveLength(1);
  expect(fixture.reopen().assistant.turns.greeting()).toBeNull();
});

test("typing during the introduction queues a separate user turn after the agent reply",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const greetingReply=Promise.withResolvers<string>();
  const sent:Completion[]=[];
  const {service}=assistantService(store,async input=>{
    sent.push(input);
    return sent.length===1 ? greetingReply.promise : "Done";
  });
  const api=service.requests(()=>{});
  const outbox=new ChatOutboxes(api,address=>service.outboxState(address),()=>{});
  const model={provider:"fixture",model:"mock"};
  const id=await api.saveAgent({...bot,greeting:model});
  const target={id,scope:"agent"} as const;
  const state=await api.conversations(target);
  const address={...target,thread:state.activeThread!};
  const request={...address,prompt:"Plan",expected:{...model,agentRevision:1}};
  await outbox.requests.changeOutbox({...address,command:{action:"add",item:{id:"first",request},attempt:state.runId}});
  await Bun.sleep(0);
  expect(sent).toHaveLength(1);
  expect(outbox.pending).toBe(true);
  greetingReply.resolve("Intro");
  await Bun.sleep(0);
  outbox.wake({kind:"conversation",target,thread:address.thread});
  await Bun.sleep(0);
  expect(sent).toHaveLength(2);
  expect((await api.conversations(address)).messages.map(item=>item.body)).toEqual(["Intro","Plan","Done"]);
  expect(outbox.pending).toBe(false);
});
