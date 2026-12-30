import { expect, test } from "bun:test";
import { readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { ModelUnavailable, type AssistantProvider } from "../src/contract/provider";
import { LibraryFixture } from "./fixtures/library";
import { assistantRequests, assistantService } from "./fixtures/assistant";

test("Unity summary history keeps requested and fallback destinations without a live catalog",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const primary={provider:"Pi",model:`unity-${crypto.randomUUID()}`,workspace:"first.cloud.databricks.com",service:"system.ai.first"};
  const fallback={provider:"Pi",model:`unity-${crypto.randomUUID()}`,workspace:"second.cloud.databricks.com",service:"system.ai.second"};
  const {service,provider}=assistantService(store,async input=>{
    if (input.model===primary.model) throw new ModelUnavailable("unavailable");
    expect(input.model).toBe(fallback.model);
    return "Summary";
  });
  provider.models=async()=>[primary,fallback];
  store.preferences.save({...store.preferences.read(),summaryProvider:"Pi",summaryModel:primary.model,
    summaryFallbackProvider:"Pi",summaryFallbackModel:fallback.model});
  await service.requests(()=>{}).generate({id,operation:"summary",base:null,prompt:""});
  provider.models=async()=>[];
  expect(fixture.reopen().documents.read({id,kind:"summary"}).source).toMatchObject({
    provider:`Dahlia / ${fallback.workspace}`,model:fallback.service,
    requested:{provider:`Dahlia / ${primary.workspace}`,model:primary.service},
  });
});

test("a legacy chat default does not block a separate Pi summary",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const sent:string[]=[];
  const api=assistantRequests(store,async input=>{sent.push(input.provider);return "Summary";});
  store.preferences.save({...store.preferences.read(),provider:"Codex",model:"legacy"});
  await api.generate({id,operation:"summary",base:null,prompt:""});
  expect(sent).toEqual(["fixture"]);
});

test("chat cannot clear a failed automatic summary; a saved summary clears only that error", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  let offline = true;
  const {service, errors} = assistantService(store, async () => {
    if (offline) throw new Error("offline");
    return "成功";
  });
  service.afterTranscript(id, store.preferences.recording());
  await Bun.sleep(0);
  const failure = errors.get(id, "summary")!;
  expect(failure.message).toContain("offline");
  expect(errors.list(other)).toEqual([]);
  offline = false;
  const api = service.requests(key => store.requireMeeting(key));
  await api.generate({id, operation: "chat", prompt: "確認"});
  expect(errors.list(id)).toEqual([failure]);
  errors.report(id, "transcription", "文字起こしエラー");
  await api.generate({id, operation: "summary", prompt: "", base: null});
  expect(errors.list(id).map(error => error.message)).toEqual(["文字起こしエラー"]);
});

test("a batch cannot start if image sharing changed since the confirmation", () => {
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {service} = assistantService(store, async () => {throw new Error("unexpected model request");});
  const api = service.requests(key => store.requireMeeting(key));
  store.preferences.save({...store.preferences.read(), imageProvider:"fixture", imageModel:"vision", summaryImages:true});
  expect(() => api.summarizeMany({ids:[id],summaryImages:false})).toThrow("画像の送信設定");
  expect(service.summaryActivity().batch).toBeUndefined();
});

test("batch protects pending edits, continues after failure and never saves a cancelled reply",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const reply = Promise.withResolvers<string>();
  const {service} = assistantService(store, ()=>reply.promise);
  const api = service.requests(key=>store.requireMeeting(key));
  expect(()=>api.summarizeMany({ids:[id,id]})).toThrow();
  api.summarizeMany({ids:[id,other]});
  const first = service.summaryActivity().batch!.runId;
  expect(service.state(id).generating).toBe("summary");
  expect(service.summaryActivity().summaries).toMatchObject([{id, batch:true}]);
  expect(service.state(other).generating).toBeUndefined();
  store.documents.save({id:other,kind:"summary",body:"edited",base:null});
  reply.resolve("auto");
  await Bun.sleep(0);
  expect(service.summaryActivity().batch).toMatchObject({saved:1,status:"finished",failures:[{id:other}]});
  expect(store.documents.read({id:other,kind:"summary"}).body).toBe("edited");
  api.dismissBatch({runId:first});
  store.library.organize({id,trashed:true});
  api.summarizeMany({ids:[id,other]});
  await Bun.sleep(0);
  expect(service.summaryActivity().batch).toMatchObject({saved:1,status:"finished",failures:[{id}]});
  api.dismissBatch({runId:first});
  expect(service.summaryActivity().batch?.status).toBe("finished");
  api.dismissBatch({runId:service.summaryActivity().batch!.runId});
  store.library.organize({id,trashed:false});
  api.summarizeMany({ids:[id,other]});
  api.stopBatch({runId:first});
  expect(service.summaryActivity().batch?.status).toBe("running");
  api.stopBatch({runId:service.summaryActivity().batch!.runId});
  expect(service.summaryActivity().summaries).toMatchObject([{id,batch:true,stage:"stopping"}]);
  await Bun.sleep(0);
  expect(service.summaryActivity().batch).toMatchObject({saved:0,status:"stopped",failures:[]});
  expect(service.summaryActivity().summaries).toEqual([]);
  expect(store.documents.read({id,kind:"summary"}).history).toHaveLength(1);
});

test("summary vision is opt-in and sees only edited, visible images without captions",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const calls:Parameters<AssistantProvider["complete"]>[0][]=[];
  const api=assistantRequests(store, async input=>{calls.push(input);return input.images ? '{"indices":[1],"descriptions":["解析結果"]}' : "要約";});
  const shot=store.addShot(id,new Uint8Array([1,2]),2000);
  store.editImage(id,shot,0,{left:0,right:0.5,top:0,bottom:1},new Uint8Array([3]),"切抜");
  store.documents.annotate({id,shot:store.addShot(id,new Uint8Array([4]),3000),caption:"",hidden:true});
  store.documents.annotate({id,shot:store.addShot(id,new Uint8Array([5]),4000),caption:"手動",hidden:false});
  const request={id,operation:"summary",base:null,prompt:""} as const;
  const base=await api.generate(request);
  expect(calls.map(call=>call.model)).toEqual(["mock"]);
  store.preferences.save({...store.preferences.read(),imageProvider:"fixture",imageModel:"vision",summaryImages:true});
  await api.generate({...request,base});
  expect(calls.map(call=>call.model)).toEqual(["mock","vision","mock"]);
  expect(calls[1]?.images).toEqual(["Aw=="]);
  expect(calls[1]?.prompt).not.toContain("予算");
  expect(calls[2]?.images).toBeUndefined();
  expect(calls[2]?.prompt).toContain("解析結果");
  expect(calls[2]?.prompt).toContain("手動");
  expect(store.shots(id).find(item=>item.id===shot)?.caption).toBe("");
});

test.each(["hide", "disable", "crop", "trash", "edit"])("summary rechecks inputs after image recognition: %s", async change => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const shot=store.addShot(id,new Uint8Array([1]),2000);
  let calls=0;
  const api=assistantRequests(store, async (input,signal)=>{
    calls++;
    if (change === "trash") store.library.organize({id, trashed: true});
    if (change === "edit") store.edit({id, title: "朝会", note: "議題を訂正"});
    if (change==="hide") store.documents.annotate({id,shot,hidden:true,caption:""});
    if (change==="crop") store.editImage(id,shot,0,{left:0,right:0.5,top:0,bottom:1},new Uint8Array([2]),"");
    if (change==="disable") {
      await api.configure({preferences:{...store.preferences.read(),summaryImages:false}});
      expect(signal.aborted).toBe(true);
    }
    return "説明";
  });
  store.preferences.save({...store.preferences.read(),imageProvider:"fixture",imageModel:"vision",summaryImages:true});
  await expect(api.generate({id,operation:"summary",base:null,prompt:""})).rejects.toThrow();
  expect(calls).toBe(1);
  expect(store.documents.current({id,kind:"summary"})).toBeNull();
});

test("external profile is selected natively, reread per request and never overwrites the managed draft",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, root} = fixture;
  const calls:string[]=[];
  let choice:string|undefined;
  const api=assistantRequests(store, async input=>{calls.push(input.system);return "回答";},async()=>choice);
  const draft="保存した自己紹介";
  expect(await api.switchProfile({source:"file",draft})).toBeNull();
  expect(store.preferences.read().profile).toBe("");
  choice=join(root,"profile.txt");
  const original="  名前\n"+"長文".repeat(90000)+"  \n";
  writeFileSync(choice,original);
  await expect(api.configure({preferences:{...store.preferences.read(),profilePath:choice}})).rejects.toThrow("ファイル選択");
  expect(await api.switchProfile({source:"file",draft})).toEqual({profile:draft,profilePath:choice});
  await expect(api.configure({preferences:{...store.preferences.read(),profile:"変更"}})).rejects.toThrow("ファイル選択");
  const chat={id,operation:"chat",prompt:"質問"} as const;
  await api.generate(chat);
  expect(calls[0]?.startsWith(original)).toBe(true);
  writeFileSync(choice,"更新した外部テキスト");
  await api.generate({id,operation:"summary",base:null,prompt:""});
  expect(calls[1]).toContain("更新した外部テキスト");
  expect(readFileSync(choice,"utf8")).toBe("更新した外部テキスト");
  rmSync(choice);
  await api.generate(chat);
  expect(calls[2]).not.toContain(draft);
  const otherFile=join(root,"different.txt");
  writeFileSync(otherFile,"選択していないテキスト");
  symlinkSync(otherFile,choice);
  await api.generate(chat);
  expect(calls[3]).not.toContain("選択していないテキスト");
  expect(await api.switchProfile({source:"managed",draft:""})).toEqual({profile:draft,profilePath:""});
  await api.generate(chat);
  expect(calls[4]).toContain(draft);
});

test("summary style and model are independent of chat and custom instructions are opt-in",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const calls:Parameters<AssistantProvider["complete"]>[0][]=[];
  const api = assistantRequests(store, async input=>{calls.push(input);return "回答";});
  const settings={...store.preferences.read(),instructions:"chat only",profile:"me@example.test",summaryProvider:"test",summaryModel:"special"};
  store.preferences.save(settings);
  const request = {id,operation:"summary",base:null,prompt:""} as const;
  const base = await api.generate({...request,detail:"brief"});
  expect(calls[0]).toMatchObject({provider:"test",model:"special"});
  expect(calls[0]?.system).toContain("few bullets");
  expect(calls[0]?.system).not.toContain("chat only");
  expect(calls[0]?.system).toContain(settings.profile);
  await api.generate({id,operation:"chat",prompt:"質問"});
  expect(calls[1]?.system).toContain("chat only");
  expect(calls[1]?.model).toBe("mock");
  store.preferences.save({...settings,applyToSummary:true,detail:"detailed"});
  await api.generate({...request,base});
  expect(calls[2]?.system).toContain("chat only");
  expect(calls[2]?.system).toContain("alternatives");
});

test("a regeneration can choose its own summary model without changing settings",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const calls:Parameters<AssistantProvider["complete"]>[0][]=[];
  const api = assistantRequests(store, async input=>{calls.push(input);return "回答";});
  store.preferences.save({...store.preferences.read(),summaryProvider:"test",summaryModel:"special"});
  const model = {provider:"fixture",model:"vision",thinking:"high"} as const;
  const images = await api.reviewSummaryImages({id,model});
  await api.generate({id,operation:"summary",base:null,prompt:"",model,imageSelection:{revision:images.revision,included:[]}});
  expect(calls[0]).toMatchObject({provider:"fixture",model:"vision"});
  expect(store.documents.read({id,kind:"summary"}).source?.requested).toEqual(model);
  expect(store.preferences.read().summaryModel).toBe("special");
  const invalid = async (run:()=>unknown) => expect(Promise.resolve().then(run)).rejects.toThrow("要約のモデル");
  await invalid(()=>api.generate({id,operation:"chat",prompt:"質問",model}));
  await invalid(()=>api.reviewSummaryImages({id,model:{provider:"",model:"vision"}}));
  await invalid(()=>api.generate({id,operation:"summary",base:null,prompt:"",model:{...model,thinking:"huge" as never}}));
});

test("talk and timeline summaries preserve evidence, overrides and the style of each revision", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const {recording} = store.beginRecording(id);
  store.recordings.saveTranscript(recording, [{source:"system", startMs:65000, endMs:67000, text:"デモを始めます"}]);
  store.recordings.finish(recording, "finished");
  const calls: Parameters<AssistantProvider["complete"]>[0][] = [];
  const {service} = assistantService(store, async input => {
    calls.push(input);
    return `回答 ${calls.length}`;
  });
  const api = service.requests(key => store.requireMeeting(key));
  const settings = {...store.preferences.read(), detail:"eventSummary" as const};
  store.preferences.save(settings);
  service.afterTranscript(id, store.preferences.recording());
  await Bun.sleep(0);
  const key = {id, kind:"summary"} as const;
  const talk = store.documents.read(key);
  expect(talk.source?.detail).toBe("eventSummary");
  expect(calls[0]?.system).toContain("key claims");
  expect(calls[0]?.system).not.toContain(settings.summaryPrompt);
  expect(calls[0]?.prompt).toContain("00:01:05 Mac デモを始めます");
  store.preferences.save({...settings, summaryPrompt:"固有名詞は原語で"});
  api.summarizeMany({ids:[id], detail:"eventTimeline"});
  await Bun.sleep(0);
  expect(service.summaryActivity().batch).toMatchObject({status:"finished", saved:1});
  expect(calls[1]?.system).toContain("chronological order");
  expect(calls[1]?.system).toContain("questions and answers");
  expect(calls[1]?.system).toContain("固有名詞は原語で");
  expect(calls[1]?.prompt).toContain("00:01:05");
  const timeline = store.documents.read(key);
  expect(timeline.source?.detail).toBe("eventTimeline");
  expect(store.documents.read({...key, revision:talk.current!}).source?.detail).toBe("eventSummary");
  await api.generate({id, operation:"summary", base:timeline.current, prompt:"例を残して", detail:"eventSummary"});
  expect(calls[2]?.prompt).toContain("例を残して");
  expect(calls[2]?.system).toContain("固有名詞は原語で");
  expect(store.preferences.read().detail).toBe("eventSummary");
});

test("invalid summary styles cannot enqueue work or reach the model", async () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const {service} = assistantService(store, async () => { throw new Error("unexpected generation"); });
  const api = service.requests(key => store.requireMeeting(key));
  const detail = "constructor" as never;
  expect(() => api.summarizeMany({ids:[id], detail})).toThrow("要約スタイル");
  expect(service.summaryActivity().batch).toBeUndefined();
  await expect(api.generate({id, operation:"summary", base:null, prompt:"", detail})).rejects.toThrow("要約スタイル");
  expect(store.documents.current({id, kind:"summary"})).toBeNull();
});

test("summary inputs stay pinned during generation, restoration and backup without recycling old summaries",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const {recording} = store.beginRecording(id);
  store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:30,text:"決定"}]);
  store.recordings.finish(recording,"finished");
  const key = {id,kind:"summary"} as const;
  const {documents} = store;
  const base = documents.save({...key,base:null,body:"以前の誤り"}).current;
  const revision = documents.summaryRevisions(id)[0]!;
  const api = assistantRequests(store, async input=>{
    expect(input.prompt).toContain("決定");
    expect(input.prompt).not.toContain("以前の誤り");
    documents.correct({id,recording,revision,ordinal:0,text:"未決"});
    return "要約";
  });
  const generated = await api.generate({id,operation:"summary",prompt:"非公開の指示",base,detail:"brief"});
  const source = {provider:"fixture",model:"mock",requested:{provider:"fixture",model:"mock"},detail:"brief" as const,language:store.preferences.read().language,revisions:[revision]};
  expect(documents.read(key).source).toEqual(source);
  expect(documents.summaryRevisions(id)).not.toEqual([revision]);
  const changed = documents.save({...key,base:generated,body:"訂正"});
  expect(changed.source).toBeUndefined();
  const restore = {...key,base:changed.current,restoreFrom:generated,body:"要約"};
  expect(()=>documents.save({...restore,body:"別の本文"})).toThrow("復元元");
  expect(documents.save(restore).source).toEqual(source);
  await store.backups.restore(await store.backups.create());
  const copy = store.library.search({query:"要約"}).items.find(item=>item.id!==id)!.id;
  const copiedRevision = store.details(copy).recordings[0]!.revisions[1]!.id;
  expect(copiedRevision).not.toBe(revision);
  expect(documents.read({...key,id:copy}).source).toEqual({...source,revisions:[copiedRevision]});
});

test("a late response never overwrites edits or commits after interruption", async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const {service} = assistantService(store, async()=>"書き換え");
  const api=service.requests(key=>store.requireMeeting(key));
  const request = {id,operation:"summary",base:null,prompt:""} as const;
  const pending = api.generate(request);
  const key = {id,kind:"summary"} as const;
  const saved = store.documents.save({...key,base:null,body:"編集"});
  await expect(pending).rejects.toThrow("新しい版");
  const next = api.generate({...request,base:saved.current});
  api.interrupt({id,runId:service.state(id).generationRunId!});
  await expect(next).rejects.toThrow();
  expect(store.documents.read(key)).toEqual(saved);
});
