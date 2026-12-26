import { expect, test } from "bun:test";
import { newDraftAddress } from "../src/contract/chat-draft";
import type { WorkspaceChange } from "../src/contract/workspace";
import { Assistant } from "../src/main/assistant";
import type { ActionReviewer, Completion, ReviewAction, ReviewVerdict } from "../src/contract/provider";
import { PiReviews } from "../src/platform/pi-reviews";
import { assistantRequests, assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const external={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};

test("every window can rebind navigation only when its draft is accepted, even if generation fails",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {provider,errors}=assistantService(store,async()=>{throw new Error("offline");});
  const changes:WorkspaceChange[]=[];
  const service=new Assistant(store,provider,change=>changes.push(change),{errors,media:{preview:async()=>""}});
  const api=service.requests(id=>store.requireMeeting(id));
  const target={id:"",scope:"personal" as const};
  const resolved=()=>changes.filter(change=>change.kind==="conversation" && change.resolvedDraft!==undefined);
  for (const draft of ["",newDraftAddress()]) {
    changes.length=0;
    await expect(api.sendChat({...target,draft,prompt:"invalid",initialApproval:"fullAccess"})).rejects.toThrow("承認方法");
    expect(resolved()).toBeEmpty();
    const thread=await api.sendChat({...target,draft,prompt:"accepted",initialApproval:"autoReview"});
    await Bun.sleep(0);
    expect(resolved()).toEqual([{kind:"conversation",target,thread,resolvedDraft:draft}]);
    expect(store.assistant.threads(target).some(row=>row.id===thread)).toBe(true);
  }
});

test("only the submitted draft transfers approval; draft addresses never become saved threads",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const api=assistantRequests(store,async()=>"Done");
  const first=newDraftAddress(),second=newDraftAddress();
  const mode=async(thread:string)=>(await api.conversations({id,thread})).approval;
  await api.setChatApproval({id,thread:first,previous:"autoReview",mode:"fullAccess"});
  await api.setChatApproval({id,thread:second,previous:"autoReview",mode:"ask"});
  expect(await mode("")).toBe("autoReview");
  expect((await api.conversations({id:other,thread:first})).approval).toBe("autoReview");
  expect((await api.refreshChat({id,thread:first,includePage:true,changed:[]})).page?.approval).toBe("fullAccess");
  expect(()=>store.assistant.requireChat({id,thread:first})).toThrow();
  await expect(api.sendChat({id,draft:"draft:bogus",prompt:"invalid"})).rejects.toThrow("会話");
  await expect(api.sendChat({id,draft:second,prompt:"stale",initialApproval:"fullAccess"})).rejects.toThrow("承認方法");
  expect(store.assistant.threads({id})).toHaveLength(0);
  const thread=await api.sendChat({id,draft:second,prompt:"started",initialApproval:"ask"});
  await Bun.sleep(0);
  expect(await mode(thread)).toBe("ask");
  expect(await mode(second)).toBe("autoReview");
  expect(await mode(first)).toBe("fullAccess");
  expect((await api.conversations({id,thread:second})).messages).toBeEmpty();
  await expect(api.sendChat({id,thread,draft:first,prompt:"replace"})).rejects.toThrow("会話");
  await expect(api.sendChat({id,draft:thread,prompt:"spoof"})).rejects.toThrow("会話");
  expect(store.assistant.threads({id}).map(row=>row.id)).toEqual([thread]);
});

test("draft approvals follow the target between windows, transfer once and never persist with a thread",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const api=assistantRequests(store,async()=>"Done");
  const draft={id,thread:""};
  const select={...draft,mode:"ask",previous:"autoReview"} as const;
  expect((await api.conversations(draft)).approval).toBe("autoReview");
  await api.setChatApproval(select);
  expect((await api.refreshChat({...draft,includePage:true,changed:[]})).page?.approval).toBe("ask");
  expect((await api.conversations({...draft,id:other})).approval).toBe("autoReview");
  expect(()=>api.setChatApproval({...select,mode:"fullAccess"})).toThrow("承認方法");
  expect(()=>api.setChatApproval({...select,scope:"personal"})).toThrow();
  await expect(api.sendChat({id,prompt:"stale",initialApproval:"autoReview"})).rejects.toThrow("承認方法");
  await expect(api.sendChat({id,prompt:"missing"})).rejects.toThrow("承認方法");
  expect(store.assistant.threads({id})).toHaveLength(0);
  const thread=await api.sendChat({id,prompt:"new",initialApproval:"ask"});
  await Bun.sleep(0);
  expect((await api.conversations({id,thread})).approval).toBe("ask");
  expect((await api.conversations(draft)).approval).toBe("autoReview");
  expect(()=>api.setChatApproval({...select,id:other,thread})).toThrow("承認方法");
  await expect(api.sendChat({id,thread,prompt:"replace",initialApproval:"fullAccess"})).rejects.toThrow();
  await api.setChatApproval({id,thread,previous:"ask",mode:"fullAccess"});
  await api.sendChat({id,thread,prompt:"new session",freshSession:true});
  await Bun.sleep(0);
  expect((await api.conversations({id,thread})).approval).toBe("fullAccess");
  expect((await assistantRequests(store,async()=>"Done").conversations({id,thread})).approval).toBe("autoReview");
  await api.updateThread({id,thread,archived:true});
  expect(()=>api.setChatApproval({...select,thread})).toThrow("承認方法");
  await api.updateThread({id,thread,archived:false});
  expect((await api.conversations({id,thread})).approval).toBe("autoReview");
});

test("a pending review cannot be overridden by switching mode, and clearing the review model asks the user instead",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const start=Promise.withResolvers<Completion>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async input=>{start.resolve(input);return reply.promise;});
  const preferences=store.preferences.read();
  for (const reviewModel of ["","unknown"]) {
    await expect(api.configure({preferences:{...preferences,reviewModel,reviewProvider:"test"}})).rejects.toThrow("モデル");
  }
  const special={provider:"test",model:"special"};
  await api.configure({preferences:{...preferences,reviewModel:special.model,reviewProvider:special.provider}});
  const thread=await api.sendChat({id,prompt:"write message",external});
  const completion=await start.promise;
  expect(completion.external?.interactiveMcp).toBe(true);
  const review=completion.external!.review;
  const actions:ReviewAction[]=[];
  const first=Promise.withResolvers<ReviewVerdict>();
  completion.registerReviewer!(async action=>{
    actions.push(action);
    return actions.length===1 ? first.promise : {decision:"allow"};
  });
  const rejected:string[]=[];
  const pending=review("send",{text:"review me"},reason=>rejected.push(reason));
  expect((await api.conversations({id,thread})).reviewing).toBe(true);
  expect(actions[0]).toEqual({tool:"send",input:{...external,owner:"Pi",arguments:{text:"review me"}},model:special});
  await api.setChatApproval({id,thread,previous:"autoReview",mode:"fullAccess"});
  first.resolve({decision:"deny",reason:"Not authorized"});
  expect(await pending).toBe(false);
  expect(rejected).toEqual(["Not authorized"]);
  expect((await api.conversations({id,thread})).review).toBeUndefined();
  expect(await review("send",{})).toBe(true);
  expect(actions).toHaveLength(1);
  await api.setChatApproval({id,thread,previous:"fullAccess",mode:"ask"});
  const manual=review("send",{});
  const card=(await api.conversations({id,thread})).review!;
  expect(card.fallback).toBeUndefined();
  await api.setChatApproval({id,thread,previous:"ask",mode:"autoReview"});
  await api.reviewTool({id,thread,review:card.id,allow:false});
  expect(await manual).toBe(false);
  expect(await review("send",{})).toBe(true);
  expect(actions[1].model).toEqual(special);
  await api.configure({preferences});
  const unconfigured=review("send",{});
  await Bun.sleep(0);
  const asked=(await api.conversations({id,thread})).review!;
  expect(asked.fallback).toBe("unconfigured");
  expect(actions).toHaveLength(2);
  await api.reviewTool({id,thread,review:asked.id,allow:true});
  expect(await unconfigured).toBe(true);
  reply.resolve("Done");
  await Bun.sleep(0);
  expect(await review("send",{})).toBe(false);
});

test("settings changes pass the effective diff and reason to review, not a mutable commit object",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const verdicts:ReviewAction[]=[];
  const outcome=Promise.withResolvers<string>();
  const {service}=assistantService(store,async input=>{
    input.registerReviewer!(async action=>{verdicts.push(action);return {decision:"deny",reason:"Declined by reviewer"};});
    const result=await input.tools!.execute("settings_set",{changes:[{id:"appearance.textSize",value:17}],reason:"Readability"});
    outcome.resolve(result);
    return "Declined";
  },{language:()=>"ja",open:async()=>false,meetingApplications:async()=>[],refresh:()=>{throw new Error("Unexpected edit");}});
  store.preferences.save({...store.preferences.read(),reviewProvider:"test",reviewModel:"special"});
  const api=service.requests(key=>store.requireMeeting(key));
  const thread=await api.sendChat({id,prompt:"font size"});
  expect(JSON.parse(await outcome.promise)).toEqual({applied:[],success:false,approval:"declined",error:"Declined by reviewer"});
  expect(verdicts).toMatchObject([{tool:"settings_set",input:{reason:"Readability",changes:[{before:14,after:17}]}}]);
  expect(store.preferences.read().textSize).toBe(14);
  await Bun.sleep(0);
  const attempt=(await api.conversations({id,thread})).messages.at(-1)!.work![0]!.attempt;
  const history=await api.chatOperations({id,thread,attempt});
  expect(history.items).toMatchObject([{name:"settings_set",status:"declined",input:{changes:1}}]);
  expect(JSON.stringify(history)).not.toMatch(/Declined by reviewer|Readability|textSize/);
});

test("review IPC pairs out-of-order verdicts, ignores unrelated messages and resolves on exit",async()=>{
  let review!:ActionReviewer;
  const sent:object[]=[];
  const reviews=new PiReviews(register=>{review=register;},message=>sent.push(message),async()=>null,()=>{});
  const action={tool:"write",input:{},model:{provider:"test",model:"special"}};
  const first=review(action),second=review(action),third=review(action);
  await Bun.sleep(0);
  expect(sent).toHaveLength(3);
  expect(reviews.receive({id:2,review:true})).toBe(false);
  expect(reviews.receive({reviewResult:2,verdict:{decision:"allow"}})).toBe(true);
  reviews.receive({reviewResult:2,verdict:{decision:"deny",reason:"late reply"}});
  reviews.receive({reviewResult:1,verdict:{decision:"invalid"}});
  reviews.end();
  const unavailable={decision:"ask",cause:"unavailable"} as const;
  expect(await Promise.all([first,second,third,review(action)])).toEqual([unavailable,{decision:"allow"},unavailable,unavailable]);
  expect(sent).toHaveLength(3);
});

test("a disconnected reviewer is never invoked after a delayed model lookup",async()=>{
  let review!:ActionReviewer;
  const key=Promise.withResolvers<null>();
  let connected=true;
  const sent:object[]=[];
  new PiReviews(register=>{review=register;},message=>sent.push(message),()=>key.promise,()=>{if (!connected) throw new Error("changed");});
  const pending=review({tool:"send",input:{},model:{provider:"test",model:"special"}});
  connected=false;
  key.resolve(null);
  await expect(pending).rejects.toThrow("changed");
  expect(sent).toHaveLength(0);
});
