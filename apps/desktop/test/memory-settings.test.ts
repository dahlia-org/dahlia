import { expect, test } from "bun:test";
import { emptyMemory } from "../src/contract/assistant";
import { pinChatDestination } from "../src/main/chat-destination";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const memory=emptyMemory+"- only for this Agent";
const active={...initial,memory,paused:false};

test("app memory switches only narrow individual grants and never move memory into their preview",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const contexts:unknown[]=[];
  const api=assistantRequests(store,async input=>{
    input.beforeSend?.();
    contexts.push(JSON.parse(input.prompt).context.memory);
    return "reply";
  });
  const id=await api.saveAgent(active);
  const other=await api.saveAgent({...initial,name:"Other",remember:false,dreaming:false});
  const target={id,scope:"agent",operation:"chat",prompt:"hello"} as const;
  const preview=await api.memoryStatus({});
  expect(preview).toEqual({agentMemory:true,memoryReview:true,agents:[{id,name:initial.name,dreaming:true,paused:false}]});
  const thread=await api.generate(target);
  const check=pinChatDestination(store,{},target);
  const unchanged=pinChatDestination(store,{},{...target,id:other});
  const original=store.assistant.agent(id);
  await api.configure({preferences:{...store.preferences.read(),agentMemory:false}});
  expect((await api.conversations({...target,thread})).agentMemory).toBe(false);
  expect(check).toThrow();
  unchanged();
  await api.generate({...target,thread});
  expect(store.assistant.memoryReview(Date.now()+1000)).toBeUndefined();
  await api.configure({preferences:{...store.preferences.read(),agentMemory:true,memoryReview:false}});
  await api.generate({...target,thread});
  await api.generate({...target,id:other});
  expect(contexts).toEqual([memory,undefined,memory,undefined]);
  const reopened=fixture.reopen();
  expect(reopened.preferences.memoryStatus()).toEqual({...preview,memoryReview:false});
  expect(reopened.assistant.agent(id)).toMatchObject({remember:true,dreaming:true,memory});
  expect(reopened.assistant.agent(id).revision).toBe(original.revision);
  expect(reopened.preferences.memoryRevision()).toBe(2);
  expect(reopened.assistant.agent(other)).toMatchObject({remember:false,dreaming:false,revision:1});
});

test("disabling Dreaming keeps a chat active without scheduling the turn, even across a quick resume",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {preferences,assistant}=store;
  const id=assistant.saveAgent(active);
  const target={scope:"agent",id} as const;
  const api=assistantRequests(store,async input=>{
    const previous=preferences.read();
    preferences.save({...previous,memoryReview:false});
    input.beforeSend?.();
    preferences.save(previous);
    input.beforeSend?.();
    return "still running";
  });
  const validate=pinChatDestination(store,{},target);
  const thread=await api.sendChat({...target,prompt:"ongoing"});
  await Bun.sleep(0);
  validate();
  expect((await api.conversations({...target,thread})).messages.map(item=>item.body)).toEqual(["ongoing","still running"]);
  expect(assistant.memoryReview(Date.now()+1000)).toBeUndefined();
});

for (const key of ["agentMemory","memoryReview"] as const) {
  test(`${key} revocation cancels pending and in-flight Dreaming without excluding future private turns`,async()=>{
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const {preferences,assistant}=store;
    const api=assistantRequests(store,async()=>"reply");
    const id=await api.saveAgent(active);
    const request={id,scope:"agent",operation:"chat",prompt:"before pause"} as const;
    const thread=await api.generate(request);
    const cutoff=Date.now()+1000;
    const review=assistant.memoryReview(cutoff)!;
    expect(review.dialogue.map(item=>item.text)).toEqual([request.prompt,"reply"]);
    preferences.save({...preferences.read(),[key]:false});
    expect(review.validate).toThrow();
    await api.generate({...request,thread,prompt:"while paused"});
    preferences.save({...preferences.read(),[key]:true});
    expect(()=>review.finish(emptyMemory)).toThrow();
    expect(assistant.agent(id).memory).toBe(memory);
    expect(assistant.memoryReview(cutoff+1)).toBeUndefined();
    await api.generate({...request,thread,prompt:"after resume"});
    expect(assistant.memoryReview(cutoff+2)?.dialogue.map(item=>item.text)).toEqual(["after resume","reply"]);
  });
}

test("disabling memory while a request waits blocks an already prepared prompt, even after re-enabling",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=assistantRequests(store,async input=>{
    expect(JSON.parse(input.prompt).context.memory).toBe(memory);
    const previous=store.preferences.read();
    store.preferences.save({...previous,agentMemory:false});
    store.preferences.save(previous);
    input.beforeSend?.();
    return "must not send";
  });
  const id=await api.saveAgent(active);
  await expect(api.generate({id,scope:"agent",operation:"chat",prompt:"not yet sent"})).rejects.toThrow("送信先");
  expect(store.assistant.memoryReview(Date.now()+1000)).toBeUndefined();
});
