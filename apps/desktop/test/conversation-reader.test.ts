import { expect, test } from "bun:test";
import { newDraftAddress } from "../src/contract/chat-draft";
import { chatUpdateLimit, preferredThread, type ChatTarget, type ChatUpdate } from "../src/contract/assistant";
import type { ChatClient } from "../src/contract/chat-window";
import { ConversationReader } from "../src/ui/chat/conversation-reader";
import { agentHome } from "../src/ui/chat/thread-shelf";
import { initial } from "./fixtures/agent-conversation";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal:ChatTarget={id:"",scope:"personal"};

test("a Bot editor opened before Home can reload the first automatic result without forking",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const {service,client}=setup(fixture);
  const id=assistant.saveAgent({...initial,paused:false,unattended:{expected:null,choice:{provider:"fixture",model:"mock"}}});
  const target={scope:"agent",id} as const;
  const api=service.requests(()=>{});
  const reader=new ConversationReader(client,target);
  expect((await reader.read(""))!.agentThread).toBe("");
  const home=assistant.turns.open(id).thread;
  assistant.append(target,home,"assistant","Automatic result");
  reader.invalidate({kind:"conversation",target,thread:home});
  const opened=(await reader.read(""))!.agentThread!;
  expect(opened).toBe(home);
  expect(()=>api.setChatApproval({...target,thread:"",previous:"autoReview",mode:"ask"})).toThrow("会話の状態");
  await api.setChatApproval({...target,thread:home,previous:"autoReview",mode:"ask"});
  expect((await api.conversations({...target,thread:home})).approval).toBe("ask");
  expect((await reader.read(opened))!.messages[0]?.body).toBe("Automatic result");
  await expect(api.sendChat({...target,draft:"",prompt:"stale"})).rejects.toThrow("会話の状態");
  expect(await api.sendChat({...target,thread:opened,prompt:"continue"})).toBe(home);
  expect(assistant.threads(target)).toHaveLength(1);
});

test("Agent navigation opens the notification dialogue, never the latest worker, draft or settled conversation",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const {service,client}=setup(fixture);
  const agent=assistant.saveAgent({...initial,paused:false});
  const target={scope:"agent",id:agent} as const;
  const reader=new ConversationReader(client,target);
  const api=service.requests(id=>fixture.store.requireMeeting(id));
  const current=()=>api.currentAgentThread({id:agent});
  expect(await current()).toBe("");
  expect(assistant.threads(target)).toEqual([]);
  const old=assistant.append(target,undefined,"user","older dialogue");
  const direct=assistant.append(target,undefined,"user","current dialogue");
  tasks.assign({agent,prompt:"work"});
  tasks.finish(tasks.claim()!,{body:"report"});
  const worker=assistant.threads(target).find(row=>row.worker)!;
  assistant.placeThreads({...target,threads:[worker],settled:false});
  const page=(await reader.read(worker.id))!;
  expect(await current()).toBe(direct);
  expect(page.agentThread).toBe(assistant.turns.current(agent)?.thread);
  expect(preferredThread({...page,activeThread:worker.id})).toBe(direct);
  const drafts={items:[],canCreate:true};
  const shelf={...page,target,drafts};
  const home=agentHome({...shelf,selected:worker})!;
  expect(home.otherSelected).toBe(true);
  expect(home.dialogue?.id).toBe(direct);
  expect(agentHome({...shelf,selected:home.dialogue})!.otherSelected).toBe(false);
  expect(agentHome({...shelf,target:personal})).toBeUndefined();
  expect(agentHome({...shelf,target:{id:fixture.id}})).toBeUndefined();
  const draft={thread:newDraftAddress(),preview:"pending",temporary:false,attached:false};
  expect(agentHome({...shelf,drafts:{...drafts,current:draft.thread,items:[draft]}})!.otherSelected).toBe(true);
  for (const [id,next] of [[direct,old],[old,""]] as const) {
    assistant.placeThreads({...target,threads:[assistant.thread(target,id)!],settled:true});
    reader.invalidate({kind:"conversation",target,thread:id});
    const updated=(await reader.read(worker.id))!;
    expect(updated.messages).toBe(page.messages);
    expect(await current()).toBe(next);
    expect(preferredThread({...updated,activeThread:worker.id})).toBe(next);
    expect(updated.threads.length).toBe(3);
  }
  assistant.placeThreads({...target,threads:[assistant.thread(target,old)!],settled:false});
  expect(await current()).toBe(old);
  assistant.update({...target,thread:old,archived:true});
  expect(await current()).toBe("");
});

test("only a new draft inherits a change to the recent model",async()=>{
  using fixture=new LibraryFixture();
  const {reader,calls}=setup(fixture);
  const thread=newDraftAddress();
  await reader.read(thread);
  const choice={provider:"fixture",model:"vision"};
  fixture.store.assistant.saveChatModel({...personal,thread:newDraftAddress()},choice);
  expect(reader.invalidate({kind:"recentChatModel"})).toBe(false);
  expect(calls).toEqual(["all"]);
  expect((await reader.read(newDraftAddress()))?.recentModel).toEqual(choice);
  expect(calls).toEqual(["all","page:0"]);
});

test("draft approval changes only reload the current editor, not persisted history rows",async()=>{
  using fixture=new LibraryFixture();
  const {reader,calls}=setup(fixture);
  const thread=newDraftAddress();
  await reader.read(thread);
  reader.invalidate({kind:"conversation",target:personal,thread:newDraftAddress()});
  await reader.read(thread);
  reader.invalidate({kind:"conversation",target:personal,thread});
  await reader.read(thread);
  expect(calls).toEqual(["all","activity:0","page:0"]);
});

test("read receipts refresh a single row without replacing rendered messages",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const {reader,calls,service}=setup(fixture);
  const question=assistant.acceptQuestion({...personal,prompt:"First"},{manual:true});
  assistant.finishQuestion(personal,question,"Answer");
  const first=(await reader.read(question.thread))!;
  expect(first.threads[0]?.unreadReply).toBe(question.attempt);
  await service.requests(id=>fixture.store.requireMeeting(id)).markChatRead({...personal,...question});
  expect(reader.invalidate({kind:"chatRead",target:{id:fixture.id},thread:question.thread})).toBe(false);
  expect(reader.invalidate({kind:"chatRead",target:personal,thread:question.thread})).toBe(true);
  const next=(await reader.read(question.thread))!;
  expect(next.messages).toBe(first.messages);
  expect(next.threads[0]?.unreadReply).toBeUndefined();
  expect(calls).toEqual(["all","activity:1"]);
});

function setup({store}:LibraryFixture) {
  const {service}=assistantService(store,async()=>"reply");
  const api=service.requests(id=>store.requireMeeting(id));
  const calls:string[]=[];
  const client:Pick<ChatClient,"conversations"|"refreshChat">={
    conversations:async request=>{calls.push("all");return api.conversations(request);},
    refreshChat:async request=>{calls.push(`${request.includePage ? "page" : "activity"}:${request.changed.length}`);return api.refreshChat(request);},
  };
  return {client,reader:new ConversationReader(client,personal),service,calls};
}

test("only changed rows cross the window boundary; sibling activity does not replace the open page",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const {reader,calls}=setup(fixture);
  const first=assistant.append(personal,undefined,"user","First");
  for (let index=0;index<40;index++) assistant.append(personal,first,"assistant",String(index));
  const second=assistant.append(personal,undefined,"user","Second");
  await reader.read();
  const latest=(await reader.read(first))!;
  const earlier=(await reader.read(first,latest.before))!;
  expect(earlier.threads).toBe(latest.threads);
  expect(earlier.messages.map(row=>row.body)).toEqual(["First"]);
  expect(reader.invalidate({kind:"outbox",target:personal,thread:first,activityChanged:false})).toBe(false);
  expect(reader.invalidate({kind:"conversation",target:{id:fixture.id},thread:first})).toBe(false);
  assistant.append(personal,second,"assistant","Sibling response");
  const third=assistant.append(personal,undefined,"user","Third");
  for (const thread of [second,third,second]) reader.invalidate({kind:"conversation",target:personal,thread});
  const updated=(await reader.read(first,latest.before))!;
  expect(updated.threads.map(row=>row.id)).toEqual([third,second,first]);
  expect(updated.messages).toBe(earlier.messages);
  expect(calls).toEqual(["all","page:0","page:0","activity:2"]);
  reader.invalidate({kind:"conversation",target:personal,thread:first});
  assistant.append(personal,first,"assistant","After");
  const current=(await reader.read(first))!;
  expect(current.messages.at(-1)?.body).toBe("After");
  expect(current.threads[0]?.id).toBe(first);
  expect(calls.at(-1)).toBe("page:1");
  reader.invalidate({kind:"conversation",target:personal});
  await reader.read(first);
  expect(calls.at(-1)).toBe("all");
});

test("a late response cannot consume a newer invalidation and unbounded changes trigger a fresh directory",async()=>{
  using fixture=new LibraryFixture();
  const {reader,client,calls}=setup(fixture);
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","Start");
  await reader.read(thread);
  const delayed=Promise.withResolvers<ChatUpdate>();
  const original=client.refreshChat;
  client.refreshChat=()=>delayed.promise;
  reader.invalidate({kind:"conversation",target:personal,thread});
  const pending=reader.read(thread);
  client.refreshChat=original;
  const sibling=assistant.append(personal,undefined,"user","Sibling");
  reader.invalidate({kind:"conversation",target:personal,thread:sibling});
  delayed.resolve({threads:[],atCapacity:true});
  expect(await pending).toBeUndefined();
  expect((await reader.read(thread))?.threads).toHaveLength(2);
  expect(calls).toEqual(["all","page:2"]);
  for (let index=0;index<=chatUpdateLimit;index++) reader.invalidate({kind:"conversation",target:personal,thread:String(index)});
  await reader.read(thread);
  expect(calls.at(-1)).toBe("all");
});

test("neither an update nor an outbox probe can cross owners or return an unrelated failure",async()=>{
  using fixture=new LibraryFixture();
  const {client,service}=setup(fixture);
  const {assistant}=fixture.store;
  const attempt=assistant.acceptQuestion({...personal,prompt:"Private"},{});
  assistant.failQuestion(attempt,false,false);
  const {thread}=attempt;
  const foreign={id:fixture.id,thread};
  const state=service.outboxState({...personal,thread});
  expect(state.failure?.status).toBe("failed");
  expect(state.failure?.retry).toBeUndefined();
  expect(state.selected?.id).toBe(thread);
  expect(service.outboxState(foreign)).toMatchObject({selected:undefined,failure:undefined});
  expect(await client.refreshChat({...foreign,changed:[thread],includePage:false})).toMatchObject({threads:[],page:undefined});
  await expect(client.refreshChat({...foreign,changed:[],includePage:true})).rejects.toThrow("会話");
  await expect(client.refreshChat({...personal,thread,changed:Array(chatUpdateLimit+1).fill(thread),includePage:false})).rejects.toThrow("会話");
});
