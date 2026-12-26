import { expect, test } from "bun:test";
import type { WorkspaceChange } from "../src/contract/workspace";
import type { Model, ModelChoice } from "../src/contract/provider";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { Assistant } from "../src/main/assistant";
import { ChatDrafts } from "../src/main/chat-drafts";
import { newDraftAddress } from "../src/contract/chat-draft";

const target = {scope:"personal", id:""} as const;
const custom:ModelChoice = {provider:"other", model:"reasoning", thinking:"high"};
const catalog:Model[] = [{...custom,levels:["low","high"]},{provider:"other",model:"plain"},{provider:"fixture",model:"mock"}];

function draftApi(fixture:LibraryFixture) {
  return new ChatDrafts(({data})=>data,()=>{},fixture.store.assistant).requests;
}

test("sending from an existing thread refreshes the Canvas destination only when the recent choice changes",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {provider,errors}=assistantService(store,async()=>"OK");
  provider.models=async()=>catalog;
  const updates:(ModelChoice|undefined)[]=[];
  const events:string[]=[];
  const receive=(change:WorkspaceChange)=>{
    events.push(change.kind);
    if (change.kind==="recentChatModel") updates.push(service.canvasDestination);
  };
  const service=new Assistant(store,provider,receive,{errors,media:{preview:async()=>""}});
  const api=service.requests(id=>store.requireMeeting(id));
  const thread=await api.sendChat({...target,prompt:"one",choice:custom});
  await Bun.sleep(0);
  const drafts=new ChatDrafts(({data})=>data,receive,store.assistant);
  const plain={provider:"other",model:"plain"};
  await drafts.requests.changeChatDraft({...target,thread:newDraftAddress(),change:{action:"model",choice:plain}});
  expect(updates).toEqual([custom,plain]);
  updates.length=0;
  await api.sendChat({...target,thread,prompt:"two"});
  expect(updates).toEqual([custom]);
  await Bun.sleep(0);
  await api.sendChat({...target,thread,prompt:"three"});
  await Bun.sleep(0);
  expect(updates).toEqual([custom]);
  expect(events).not.toContain("preferences");
});

test("new chats inherit the last manual selection, not a late answer or another thread's settings",async()=>{
  using fixture=new LibraryFixture();
  const attempts:ModelChoice[]=[];
  const {api}=chat(fixture,attempts);
  const first=await api.sendChat({...target,prompt:"one",choice:custom});
  await Bun.sleep(0);
  const second=await api.sendChat({...target,prompt:"two",choice:{provider:"other",model:"plain"}});
  await Bun.sleep(0);
  const low={...custom,thinking:"low"} as const;
  await draftApi(fixture).changeChatDraft({...target,thread:first,change:{action:"model",choice:low}});
  fixture.reopen();
  const {api:reopened}=chat(fixture,attempts);
  expect((await reopened.conversations({...target,thread:newDraftAddress()})).recentModel).toEqual(low);
  expect((await reopened.conversations({...target,thread:second})).choice).toEqual({provider:"other",model:"plain"});
  await reopened.sendChat({...target,thread:second,prompt:"again"});
  await Bun.sleep(0);
  expect((await reopened.conversations({id:fixture.id,thread:""})).recentModel).toEqual({provider:"other",model:"plain"});
  expect((await reopened.conversations({...target,thread:first})).choice).toEqual(low);
});

test("model and effort changes persist immediately per thread, even without sending another message",async()=>{
  using fixture=new LibraryFixture();
  const attempts:ModelChoice[]=[];
  const {api}=chat(fixture,attempts);
  const thread=await api.sendChat({...target,prompt:"first",choice:custom});
  await Bun.sleep(0);
  const sibling=await api.sendChat({...target,prompt:"other"});
  await Bun.sleep(0);
  const address={...target,thread};
  const low={...custom,thinking:"low"} as const;
  await draftApi(fixture).changeChatDraft({...address,change:{action:"model",choice:low}});
  const reopened=fixture.reopen();
  expect(reopened.assistant.conversations(target,thread).choice).toEqual(low);
  expect(reopened.assistant.threadModel(target,sibling)).toBeUndefined();
  expect(reopened.assistant.conversations(target,thread).messages).toHaveLength(2);
  expect(attempts).toHaveLength(2);
  const plain={provider:"other",model:"plain"};
  await draftApi(fixture).changeChatDraft({...address,change:{action:"model",choice:plain}});
  expect(fixture.reopen().assistant.threadModel(target,thread)).toEqual(plain);
  const drafts=draftApi(fixture);
  expect(()=>drafts.changeChatDraft({id:fixture.id,thread,change:{action:"model",choice:null}})).toThrow();
  expect(()=>drafts.changeChatDraft({...address,change:{action:"model",choice:{...plain,thinking:"invalid" as never}}})).toThrow();
  expect(fixture.store.assistant.threadModel(target,thread)).toEqual(plain);
  await drafts.changeChatDraft({...address,change:{action:"model",choice:null}});
  expect(fixture.reopen().assistant.threadModel(target,thread)).toBeUndefined();
});

test("unsent drafts remember their own model and never carry it over to a different chat",async()=>{
  using fixture=new LibraryFixture();
  const address={...target,thread:newDraftAddress()};
  const other={...target,thread:newDraftAddress()};
  await draftApi(fixture).changeChatDraft({...address,change:{action:"model",choice:custom}});
  fixture.reopen();
  const drafts=draftApi(fixture);
  expect(await drafts.chatDraftMarkers(target)).toEqual([{thread:address.thread,attached:false,model:true}]);
  expect(await drafts.chatDraftMarkers({id:fixture.id})).toEqual([]);
  await drafts.changeChatDraft({...address,change:{action:"model",choice:null}});
  expect(await drafts.chatDraftMarkers(target)).toEqual([]);
  await drafts.changeChatDraft({...address,change:{action:"model",choice:custom}});
  expect((await drafts.chatDraft(address)).choice).toEqual(custom);
  expect((await drafts.chatDraft(other)).choice).toBeUndefined();
  expect((await drafts.chatDraft({id:fixture.id,thread:address.thread})).choice).toBeUndefined();
  expect(fixture.store.assistant.threads(target)).toHaveLength(0);
  const attempts:ModelChoice[]=[];
  const {api}=chat(fixture,attempts);
  const thread=await api.sendChat({...target,draft:address.thread,initialApproval:"autoReview",prompt:"use draft",expected:custom});
  await Bun.sleep(0);
  expect(attempts).toEqual([custom]);
  fixture.reopen();
  expect(fixture.store.assistant.threadModel(target,thread)).toEqual(custom);
  expect((await draftApi(fixture).chatDraft(address)).choice).toBeUndefined();
});

test("an older send waiting on the model catalog cannot overwrite a newer effort",async()=>{
  using fixture=new LibraryFixture();
  const attempts:ModelChoice[]=[];
  const {api,provider}=chat(fixture,attempts);
  const thread=fixture.store.assistant.append(target,undefined,"user","previous");
  const catalogGate=Promise.withResolvers<Model[]>();
  provider.models=()=>catalogGate.promise;
  const sending=api.sendChat({...target,thread,choice:custom,prompt:"older"});
  const newer={...custom,thinking:"low"} as const;
  await draftApi(fixture).changeChatDraft({...target,thread,change:{action:"model",choice:newer}});
  catalogGate.resolve(catalog);
  await expect(sending).rejects.toThrow("確認中");
  expect(attempts).toBeEmpty();
  expect(fixture.reopen().assistant.threadModel(target,thread)).toEqual(newer);
});

function chat(fixture:LibraryFixture, attempts:ModelChoice[], failFirst=false) {
  const {store} = fixture;
  const {service,provider} = assistantService(store,async ({provider,model,thinking})=>{
    attempts.push({provider,model,thinking});
    if (failFirst && attempts.length===1) throw new Error("offline");
    return "回答";
  });
  provider.models=async()=>catalog;
  return {api:service.requests(id=>store.requireMeeting(id)),provider};
}

test("an explicit chat destination works without setting a default model",async()=>{
  using fixture = new LibraryFixture();
  const attempts:ModelChoice[] = [];
  const {api} = chat(fixture,attempts);
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),provider:"",model:""});
  const thread=await api.sendChat({...target,prompt:"こんにちは",choice:custom,expected:custom});
  await Bun.sleep(0);
  await api.sendChat({...target,thread,prompt:"続き"});
  await Bun.sleep(0);
  expect(attempts).toEqual([custom,custom]);
  expect(preferences.read().model).toBe("");
  expect(preferences.agentModels().defaultModel).toEqual({provider:custom.provider,model:custom.model});
  expect(preferences.chatSettings()).toMatchObject({provider:custom.provider,model:custom.model,chatThinking:"high"});
  await api.createCanvas({id:fixture.id,prompt:"diagram"});
  await Bun.sleep(0);
  expect(attempts[2]).toMatchObject({provider:custom.provider,model:custom.model});
  preferences.save({...preferences.read(),modelVisibility:{"other/reasoning":false}});
  expect(preferences.chatSettings().model).toBe("");
});

test("chat selection survives reopen and follows the default again only after explicit reset",async()=>{
  using fixture = new LibraryFixture();
  const attempts:ModelChoice[] = [];
  const {api} = chat(fixture,attempts);
  const thread = await api.sendChat({...target,prompt:"質問",choice:custom});
  await Bun.sleep(0);
  const defaults = {provider:"fixture",model:"mock"};
  expect(await api.conversations({...target,thread})).toMatchObject({defaultModel:defaults,choice:custom});
  expect(fixture.store.assistant.threadModel({id:fixture.id},thread)).toBeUndefined();
  fixture.reopen();
  const {api:reopened} = chat(fixture,attempts);
  const request = {...target,thread,prompt:"続き"};
  await reopened.sendChat(request);
  await Bun.sleep(0);
  await reopened.sendChat({...target,prompt:"別の会話"});
  await Bun.sleep(0);
  await reopened.sendChat({...request,choice:null});
  await Bun.sleep(0);
  expect(attempts).toEqual([custom,custom,defaults,defaults]);
  expect(fixture.reopen().assistant.threadModel(target,thread)).toBeUndefined();
});

test("retry can lower effort without appending a duplicate question or changing other senders",async()=>{
  using fixture = new LibraryFixture();
  const attempts:ModelChoice[] = [];
  const {api} = chat(fixture,attempts,true);
  const meeting = {id:fixture.id};
  const thread = await api.sendChat({...meeting,prompt:"質問",choice:custom});
  await Bun.sleep(0);
  const {failure} = await api.conversations({...meeting,thread});
  const low = {...custom,thinking:"low"} as const;
  await api.retryChat({...meeting,thread,...failure!.retry!,choice:low});
  await Bun.sleep(0);
  const page = await api.conversations({...meeting,thread});
  expect(page.messages.map(item=>item.body)).toEqual(["質問","回答"]);
  expect(page.choice).toEqual(low);
  await api.generate({...meeting,operation:"summary",prompt:"",base:null});
  expect(attempts).toEqual([custom,low,{provider:"fixture",model:"mock"}]);
});

test("the default effort follows the chat, not an explicit automatic selection or a summary",async()=>{
  using fixture=new LibraryFixture();
  const attempts:ModelChoice[]=[];
  const {api}=chat(fixture,attempts);
  const {preferences,assistant}=fixture.store;
  const automatic={provider:custom.provider,model:custom.model};
  const settings={...preferences.read(),...automatic,chatThinking:"high",summaryProvider:automatic.provider,summaryModel:automatic.model,
    summaryThinking:"low",profile:"private"} as const;
  preferences.save(settings);
  const thread=await api.sendChat({...target,prompt:"default",expected:custom});
  await Bun.sleep(0);
  expect((await api.conversations({...target,thread})).defaultModel).toStrictEqual(custom);
  expect(assistant.threadModel(target,thread)).toBeUndefined();
  const next={...target,thread,prompt:"next"};
  await api.sendChat({...next,choice:automatic,expected:automatic});
  await Bun.sleep(0);
  preferences.save({...settings,chatThinking:"low"});
  await api.sendChat(next);
  await Bun.sleep(0);
  await expect(api.sendChat({...next,choice:null,expected:custom})).rejects.toThrow("送信先");
  await api.sendChat({...next,choice:null});
  await Bun.sleep(0);
  preferences.save(settings);
  await api.generate({id:fixture.id,operation:"summary",prompt:"",base:null});
  expect(attempts).toEqual([custom,automatic,automatic,{...automatic,thinking:"low"},{...automatic,thinking:"low"}]);
  expect(preferences.agentModels().defaultModel).toEqual(automatic);
  expect(fixture.store.tasks.models.manual()).not.toHaveProperty("thinking");
});

test("default effort must be supported before accepting a question, including retry",async()=>{
  using fixture=new LibraryFixture();
  const attempts:ModelChoice[]=[];
  const {api}=chat(fixture,attempts,true);
  const {preferences}=fixture.store;
  const settings={...preferences.read(),provider:custom.provider,model:custom.model,chatThinking:"high"} as const;
  preferences.save(settings);
  const thread=await api.sendChat({...target,prompt:"first"});
  await Bun.sleep(0);
  const {failure}=await api.conversations({...target,thread});
  const retry={...target,thread,...failure!.retry!};
  preferences.save({...settings,chatThinking:"medium"});
  await expect(api.sendChat({...target,prompt:"unsupported"})).rejects.toThrow("推論強度");
  await expect(api.retryChat({...retry,expected:custom})).rejects.toThrow("送信先");
  preferences.save({...settings,chatThinking:"low"});
  await api.retryChat(retry);
  await Bun.sleep(0);
  expect(attempts).toEqual([custom,{...custom,thinking:"low"}]);
  expect((await api.conversations({...target,thread})).messages).toHaveLength(2);
});

test("unavailable providers, models and unsupported effort do not store or send a question",async()=>{
  using fixture = new LibraryFixture();
  const attempts:ModelChoice[] = [];
  const {api} = chat(fixture,attempts);
  for (const choice of [{...custom,provider:"missing"},{...custom,model:"unknown"},{...custom,model:"plain"},{...custom,thinking:"max"}] as const) {
    await expect(api.sendChat({...target,choice,prompt:"質問"})).rejects.toThrow("モデル");
  }
  expect((await api.conversations(target)).threads).toHaveLength(0);
  expect(attempts).toHaveLength(0);
});

test("a catalog lookup cannot silently change the selected conversation or settings",async()=>{
  using fixture = new LibraryFixture();
  const attempts:ModelChoice[] = [];
  const {api,provider} = chat(fixture,attempts);
  const {assistant,preferences} = fixture.store;
  const thread = assistant.append(target,undefined,"user","前の質問");
  for (const edit of [()=>assistant.append(target,thread,"assistant","追加"),()=>preferences.save({...preferences.read(),model:"new"})]) {
    const {promise,resolve} = Promise.withResolvers<Model[]>();
    provider.models = ()=>promise;
    const result = api.sendChat({...target,thread,prompt:"送信待ち",choice:custom});
    edit();
    resolve(catalog);
    await expect(result).rejects.toThrow("確認中");
  }
  expect(assistant.threadModel(target,thread)).toBeUndefined();
  expect(assistant.conversations(target,thread).messages).toHaveLength(2);
  expect(attempts).toHaveLength(0);
});
