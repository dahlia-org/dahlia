import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { limitedApproval, type ApprovalMode } from "../src/contract/tool-review";
import { Automation } from "../src/main/automation";
import type { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests, automaticModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};

function taskChat(store:Store,workerDenied:string[]=[]) {
  const id=store.assistant.saveAgent({...initial,...automaticModel,paused:false,workerDenied});
  const target={scope:"agent",id} as const;
  store.tasks.assign({agent:id,prompt:"Prepare"});
  store.tasks.finish(store.tasks.claim()!,{body:"Ready"});
  return {...target,thread:store.assistant.threads(target)[0]!.id};
}

test("creating a Home outside the blank composer consumes its worker permission",async()=>{
  for (const named of [true,false]) {
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const api=assistantRequests(store,async()=>"Done");
    const address=taskChat(store);
    const {id,scope}=address;
    await api.setChatApproval({id,scope,thread:"",previous:"autoReview",mode:"fullAccess"});
    if (named) await api.sendChat({id,scope,draft:"draft:"+crypto.randomUUID(),prompt:"Direct"});
    else await api.generate({id,scope,operation:"chat",prompt:"Direct"});
    await Bun.sleep(0);
    const thread=store.assistant.turns.currentThread(id);
    await api.setChatApproval({id,scope,thread,previous:"autoReview",mode:"ask"});
    await api.updateThread({id,scope,thread,archived:true});
    expect((await api.conversations(address)).workerLimit).toBe("autoReview");
    await api.setChatApproval({id,scope,thread:"",previous:"autoReview",mode:"fullAccess"});
    await api.updateThread({id,scope,thread,archived:false});
    await api.updateThread({id,scope,thread,archived:true});
    expect((await api.conversations(address)).workerLimit).toBe("autoReview");
  }
});

test("workers follow their Agent's current chat and reject independent choices",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=assistantRequests(store,async()=>"Done");
  const address=taskChat(store);
  const {id,scope}=address;
  expect((await api.conversations(address)).approval).toBe("autoReview");
  expect(()=>api.setChatApproval({...address,previous:"autoReview",mode:"fullAccess"})).toThrow("承認方法");
  const thread=store.assistant.turns.open(id).thread;
  await api.setChatApproval({id,scope,thread,previous:"autoReview",mode:"fullAccess"});
  expect(await api.conversations(address)).toMatchObject({approval:"fullAccess",workerLimit:"fullAccess"});
  expect(()=>api.setChatApproval({...address,previous:"fullAccess",mode:"ask"})).toThrow("承認方法");
  await api.setChatApproval({id,scope,thread,previous:"fullAccess",mode:"ask"});
  expect((await api.refreshChat({...address,includePage:true,changed:[]})).page).toMatchObject({approval:"ask",workerLimit:"ask"});
  const restarted=assistantRequests(fixture.reopen(),async()=>"Done");
  expect((await restarted.conversations(address)).approval).toBe("autoReview");
  expect(limitedApproval("other" as ApprovalMode,"fullAccess")).toBe("ask");
});

test("a running follow-up observes tighter worker limits, never exceeds its initial ceiling and preserves pending decisions",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const address=taskChat(store);
  const {id,scope}=address;
  const thread=store.assistant.turns.open(id).thread;
  const start=Promise.withResolvers<Completion>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async input=>{start.resolve(input);return reply.promise;});
  store.preferences.save({...store.preferences.read(),reviewProvider:"test",reviewModel:"special"});
  expect(await api.sendChat({...address,prompt:"Follow up",external})).toBe(address.thread);
  const input=await start.promise;
  expect(input.external?.interactiveMcp).toBeUndefined();
  const review=input.external!.review;
  const reviewed:string[]=[];
  input.registerReviewer!(async action=>{reviewed.push(action.tool);return {decision:"allow"};});
  expect(await review("first",{})).toBe(true);
  await api.setChatApproval({id,scope,thread,previous:"autoReview",mode:"ask"});
  const decision=review("second",{});
  const current=await api.conversations(address);
  expect(current).toMatchObject({workerLimit:"ask",approval:"ask",review:{kind:"external",name:"second"}});
  await api.setChatApproval({id,scope,thread,previous:"ask",mode:"fullAccess"});
  expect((await api.conversations(address)).workerLimit).toBe("autoReview");
  expect(()=>api.setChatApproval({...address,previous:"autoReview",mode:"fullAccess"})).toThrow("承認方法");
  await api.reviewTool({...address,review:current.review!.id,allow:false});
  expect(await decision).toBe(false);
  expect(await review("third",{})).toBe(true);
  expect(reviewed).toEqual(["first","third"]);
  reply.resolve("Done");
  await Bun.sleep(0);
  expect((await api.conversations(address)).workerLimit).toBe("fullAccess");
});

test("skipping review does not grant a restricted tool or add external access to automatic work",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const address=taskChat(store,["mcp__*","get_meeting_transcript"]);
  const {id,scope}=address;
  const thread=store.assistant.turns.open(id).thread;
  const calls:Completion[]=[];
  const complete=async (input:Completion)=>{calls.push(input);return "Done";};
  const api=assistantRequests(store,complete);
  await api.setChatApproval({id,scope,thread,previous:"autoReview",mode:"fullAccess"});
  await expect(api.sendChat({...address,prompt:"blocked",external})).rejects.toThrow("外部ツール");
  expect(calls).toHaveLength(0);
  const service=new Automation(store,{complete},()=>"idle",()=>{},()=>{});
  store.tasks.assign({agent:id,prompt:"No services"});
  await service.tick();
  expect(calls).toHaveLength(1);
  expect(calls[0]?.external).toBeUndefined();
  expect(calls[0]?.tools).toBeUndefined();
});

test("private memory reaches direct chat but never a task follow-up",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {scope,id,thread}=taskChat(store);
  store.assistant.saveAgent({...store.assistant.agent(id),memory:initial.memory+"\n- private note"});
  const systems:string[]=[];
  const api=assistantRequests(store,async input=>{systems.push(input.system);return "OK";});
  await api.generate({scope,id,operation:"chat",prompt:"Direct"});
  await api.generate({scope,id,thread,operation:"chat",prompt:"Follow up"});
  expect(systems[0]).toContain("private note");
  expect(systems[1]).not.toContain("private note");
});
