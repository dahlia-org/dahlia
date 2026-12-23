import { expect, test } from "bun:test";
import type { Completion } from "../src/contract/provider";
import { limitedApproval, type ApprovalMode } from "../src/contract/tool-review";
import { Automation } from "../src/main/automation";
import type { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};

function taskChat(store:Store,workerDenied:string[]=[]) {
  const id=store.assistant.saveAgent({...initial,paused:false,workerDenied});
  const target={scope:"agent",id} as const;
  store.tasks.assign({agent:id,prompt:"Prepare"});
  store.tasks.finish(store.tasks.claim()!,{body:"Ready"});
  return {...target,thread:store.assistant.threads(target)[0]!.id};
}

test("worker approval has its own conflict check; saving an old profile never overwrites it",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=assistantRequests(store,async()=>"Done");
  const id=await api.saveAgent({...initial,workerApprovalEdit:{previous:"autoReview",mode:"ask"}});
  const original=store.assistant.agent(id);
  expect(original.workerApproval).toBe("ask");
  await api.saveWorkerApproval({id,previous:"ask",mode:"autoReview"});
  expect(store.assistant.agent(id).revision).toBe(original.revision);
  expect(()=>api.saveWorkerApproval({id,previous:"ask",mode:"fullAccess"})).toThrow("承認方法");
  expect(()=>api.saveWorkerApproval({id,previous:"autoReview",mode:"invalid" as ApprovalMode})).toThrow("承認方法");
  expect(()=>api.saveAgent({...original,name:"Rejected",workerApprovalEdit:{previous:"ask",mode:"fullAccess"}})).toThrow("承認方法");
  expect(store.assistant.agent(id)).toMatchObject({...original,workerApproval:"autoReview"});
  await api.saveAgent({...original,name:"Renamed"});
  expect(fixture.reopen().assistant.agent(id)).toMatchObject({name:"Renamed",workerApproval:"autoReview"});
  expect(limitedApproval("other" as ApprovalMode,"fullAccess")).toBe("ask");
});

test("task replies inherit this worker's ceiling, not the direct chat, and stricter per-chat choices expire on restart",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=assistantRequests(store,async()=>"Done");
  const address=taskChat(store);
  const {id,scope}=address;
  const thread=await api.sendChat({id,scope,prompt:"Independent"});
  await Bun.sleep(0);
  await api.setChatApproval({id,scope,thread,previous:"autoReview",mode:"fullAccess"});
  expect(await api.conversations(address)).toMatchObject({approval:"autoReview",workerLimit:"autoReview"});
  expect(()=>api.setChatApproval({...address,previous:"autoReview",mode:"fullAccess"})).toThrow("承認方法");
  await api.saveWorkerApproval({id,previous:"autoReview",mode:"fullAccess"});
  expect((await api.conversations(address)).approval).toBe("fullAccess");
  await api.setChatApproval({...address,previous:"fullAccess",mode:"autoReview"});
  expect((await api.refreshChat({...address,includePage:true,changed:[]})).page).toMatchObject({approval:"autoReview",workerLimit:"fullAccess"});
  await api.saveWorkerApproval({id,previous:"fullAccess",mode:"ask"});
  expect((await api.conversations(address)).approval).toBe("ask");
  expect((await api.conversations({scope,id,thread})).approval).toBe("fullAccess");
  await api.saveWorkerApproval({id,previous:"ask",mode:"fullAccess"});
  expect((await api.conversations(address)).approval).toBe("autoReview");
  const restarted=assistantRequests(fixture.reopen(),async()=>"Done");
  expect((await restarted.conversations(address)).approval).toBe("fullAccess");
  expect((await restarted.conversations({scope,id,thread})).approval).toBe("autoReview");
});

test("a running follow-up observes tighter worker limits, never exceeds its initial ceiling and preserves pending decisions",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const address=taskChat(store);
  const {id}=address;
  const start=Promise.withResolvers<Completion>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async input=>{start.resolve(input);return reply.promise;});
  expect(await api.sendChat({...address,prompt:"Follow up",external})).toBe(address.thread);
  const input=await start.promise;
  expect(input.external?.interactiveMcp).toBeUndefined();
  const review=input.external!.review;
  const reviewed:string[]=[];
  input.registerReviewer!(async action=>{reviewed.push(action.tool);return {decision:"allow"};});
  expect(await review("first",{})).toBe(true);
  await api.saveWorkerApproval({id,previous:"autoReview",mode:"ask"});
  const decision=review("second",{});
  const current=await api.conversations(address);
  expect(current).toMatchObject({workerLimit:"ask",approval:"ask",review:{kind:"external",name:"second"}});
  await api.saveWorkerApproval({id,previous:"ask",mode:"fullAccess"});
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
  const {id}=address;
  const calls:Completion[]=[];
  const complete=async (input:Completion)=>{calls.push(input);return "Done";};
  const api=assistantRequests(store,complete);
  await api.saveWorkerApproval({id,previous:"autoReview",mode:"fullAccess"});
  await expect(api.sendChat({...address,prompt:"blocked",external})).rejects.toThrow("外部ツール");
  expect(calls).toHaveLength(0);
  const service=new Automation(store,{complete},()=>"idle",()=>{},()=>{});
  store.tasks.assign({agent:id,prompt:"No services"});
  await service.tick();
  expect(calls).toHaveLength(1);
  expect(calls[0]?.external).toBeUndefined();
  expect(calls[0]?.tools).toBeUndefined();
});
