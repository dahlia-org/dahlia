import { expect, test } from "bun:test";
import { offersTriage, triageAPI, triageModel } from "../src/contract/gateway";
import { reviewTriageRequests } from "../src/main/review-triage";
import { ChatApprovals } from "../src/main/chat-approval";
import { ToolReviews } from "../src/main/tool-reviews";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const host="fixture.cloud.databricks.com";
const other="other.azuredatabricks.net";

test("shared review dialog validates both fields before saving and rejects stale windows",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  let available=false;
  const api=reviewTriageRequests(preferences,{
    models:async()=>[{provider:"fixture",model:"review"}],
    supportsTriage:async()=>available,gatewayLogout:async()=>{},
  },()=>{});
  const previous=await api.autoReviewConfig({});
  expect(previous).toEqual({reviewProvider:"",reviewModel:"",triageHost:""});
  const value={reviewProvider:"fixture",reviewModel:"review",triageHost:host};
  await expect(api.saveAutoReview({previous,value})).rejects.toThrow("OpenJev");
  expect(await api.autoReviewConfig({})).toEqual(previous);
  available=true;
  await expect(api.saveAutoReview({previous,value:{...value,reviewModel:"missing"}})).rejects.toThrow("審査モデル");
  preferences.save({...preferences.read(),language:"English"});
  await api.saveAutoReview({previous,value});
  expect(await api.autoReviewConfig({})).toEqual(value);
  await expect(api.saveAutoReview({previous,value:previous})).rejects.toThrow("設定が変更");
  expect(fixture.reopen().preferences.read()).toMatchObject({...value,language:"English"});
});

test("each review reads the verified workspace, but a block disables triage for the rest of that run",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const approvals=new ChatApprovals();
  store.preferences.save({...store.preferences.read(),reviewProvider:"test",reviewModel:"special"});
  const {setReviewTriage}=reviewTriageRequests(store.preferences,{supportsTriage:async()=>true,gatewayLogout:async()=>{}},()=>{});
  const hosts:(string|undefined)[]=[];
  function run() {
    const reviews=new ToolReviews(new AbortController().signal,()=>{});
    reviews.policy=approvals.policy(store,{id},"test",()=>{});
    reviews.registerReviewer(async action=>{
      hosts.push(action.triageHost);
      if (action.tool==="deny") return {decision:"deny",reason:"Stop"};
      if (action.tool==="manual") return {decision:"ask",cause:"unavailable"};
      return {decision:"allow"};
    });
    return {reviews,review:reviews.external({host,service:"system.ai.google_drive"}).review};
  }
  const first=run();
  expect(await first.review("before",{})).toBe(true);
  await setReviewTriage({host,previous:""});
  expect(await first.review("after",{})).toBe(true);
  expect(await first.review("deny",{})).toBe(false);
  await setReviewTriage({host:other,previous:host});
  expect(await first.review("retry",{})).toBe(true);
  const second=run();
  const decision=second.review("manual",{});
  await Bun.sleep(0);
  second.reviews.decide(second.reviews.current!.id,false);
  expect(await decision).toBe(false);
  expect(await second.review("after manual",{})).toBe(true);
  const third=run();
  expect(await third.review("invalid",[])).toBe(false);
  expect(await third.review("after invalid",{})).toBe(true);
  expect(hosts).toEqual([undefined,host,host,undefined,other,undefined,undefined]);
});

test("triage requires the exact OpenJev service and System One on the same entry",()=>{
  const listing={name:`model-services/${triageModel}`,supported_api_types:["other",triageAPI]};
  expect(offersTriage([listing])).toBe(true);
  expect(offersTriage([{...listing,name:triageModel}])).toBe(true);
  for (const bad of [undefined,{},[null],[{...listing,name:`other.${triageModel}`}],
    [{...listing,supported_api_types:triageAPI}],[{...listing,name:"other"},{name:triageModel,supported_api_types:[]} ]]) {
    expect(offersTriage(bad)).toBe(false);
  }
});

test("triage can only be enabled after a successful check, retries and persists without changing other preferences",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {configure}=assistantRequests(store,async()=>"Done");
  const verified:string[]=[],changed:string[]=[];
  const {setReviewTriage}=reviewTriageRequests(store.preferences,{
    supportsTriage:async address=>verified.push(address)===2,gatewayLogout:async()=>{},
  },()=>changed.push(store.preferences.read().triageHost));
  const previous=store.preferences.read();
  expect(previous.triageHost).toBe("");
  await expect(configure({preferences:{...previous,triageHost:host}})).rejects.toThrow("事前審査");
  await expect(setReviewTriage({host:"invalid",previous:""})).rejects.toThrow();
  await expect(setReviewTriage({host,previous:""})).rejects.toThrow("OpenJev");
  expect(store.preferences.read()).toEqual(previous);
  await setReviewTriage({host,previous:""});
  await expect(setReviewTriage({host:other,previous:host})).rejects.toThrow("OpenJev");
  await expect(setReviewTriage({host:"",previous:""})).rejects.toThrow("設定");
  expect(verified).toEqual([host,host,other]);
  expect(changed).toEqual([host]);
  expect(fixture.reopen().preferences.read()).toEqual({...previous,triageHost:host});
});

test("turning off or disconnecting invalidates outstanding triage checks and never needs the network to turn off",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  const delayed=Promise.withResolvers<boolean>();
  const verified:string[]=[],removed:string[]=[];
  const {setReviewTriage,gatewayLogout}=reviewTriageRequests(preferences,{
    async supportsTriage(address) { verified.push(address); return address===host || delayed.promise; },
    async gatewayLogout(address) { removed.push(address); },
  },()=>{});
  await setReviewTriage({host,previous:""});
  const switching=setReviewTriage({host:other,previous:host});
  await setReviewTriage({host:"",previous:host});
  const enabling=setReviewTriage({host:other,previous:""});
  await gatewayLogout({host:other});
  const results=Promise.allSettled([switching,enabling]);
  delayed.resolve(true);
  for (const outcome of await results) {
    expect(outcome.status).toBe("rejected");
    if (outcome.status==="rejected") expect(outcome.reason.message).toContain("接続");
  }
  expect(preferences.read().triageHost).toBe("");
  await setReviewTriage({host,previous:""});
  await gatewayLogout({host:other});
  expect(preferences.read().triageHost).toBe(host);
  await gatewayLogout({host});
  expect(preferences.read().triageHost).toBe("");
  expect(verified).toEqual([host,other,other,host]);
  expect(removed).toEqual([other,other,host]);
});

test("gateway logout persists model cleanup only after success and preserves concurrent edits",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  const initial=preferences.read();
  preferences.save({...initial,provider:host,model:"chat",chatThinking:"high",summaryProvider:host,summaryModel:"summary",
    summaryThinking:"low",summaryFallbackProvider:other,summaryFallbackModel:"backup",autoSummary:true,
    imageProvider:other,imageModel:"vision",imageFallbackProvider:host,imageFallbackModel:"fallback",
    reviewProvider:other,reviewModel:"review"});
  let fail=true;
  const {gatewayLogout}=reviewTriageRequests(preferences,{
    supportsTriage:async()=>false,
    async gatewayLogout() {
      if (fail) throw new Error("logout failed");
      preferences.save({...preferences.read(),language:"English"});
    },
  },()=>{});
  const before=preferences.read();
  await expect(gatewayLogout({host})).rejects.toThrow("logout failed");
  expect(preferences.read()).toEqual(before);
  fail=false;
  await gatewayLogout({host});
  expect(fixture.reopen().preferences.read()).toEqual({...before,language:"English",provider:"",model:"",chatThinking:"",
    summaryProvider:"",summaryModel:"",summaryThinking:"",summaryFallbackProvider:"",summaryFallbackModel:"",autoSummary:false,
    imageFallbackProvider:"",imageFallbackModel:""});
});

test("disconnecting the image source stops image automation but retains the independent summary plan",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),provider:host,model:"chat",summaryProvider:other,summaryModel:"summary",
    summaryThinking:"low",autoSummary:true,imageProvider:host,imageModel:"vision",imageFallbackProvider:other,
    imageFallbackModel:"fallback",summaryImages:true,liveCanvas:true});
  const {gatewayLogout}=reviewTriageRequests(preferences,{
    supportsTriage:async()=>false,gatewayLogout:async()=>{},
  },()=>{});
  await gatewayLogout({host});
  expect(fixture.reopen().preferences.read()).toMatchObject({provider:"",model:"",autoSummary:true,
    summaryProvider:other,summaryModel:"summary",summaryThinking:"low",imageProvider:"",imageModel:"",
    imageFallbackProvider:"",imageFallbackModel:"",summaryImages:false,liveCanvas:false});
});

  test("disconnecting the explicit summary gateway pauses automation instead of routing to chat",async()=>{
    using fixture=new LibraryFixture();
    const {preferences}=fixture.store;
    preferences.save({...preferences.read(),provider:other,model:"chat",autoSummary:true,summaryProvider:host,summaryModel:"dedicated"});
    const {gatewayLogout}=reviewTriageRequests(preferences,{
      supportsTriage:async()=>false,gatewayLogout:async()=>{},
    },()=>{});
    await gatewayLogout({host});
    expect(fixture.reopen().preferences.read()).toMatchObject({provider:other,model:"chat",
      summaryProvider:"",summaryModel:"",autoSummary:false});
  });
