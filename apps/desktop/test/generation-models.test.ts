import { expect, test } from "bun:test";
import { backupFixture } from "./fixtures/backup";
import { ModelFailure, type Completion, type Model } from "../src/contract/provider";
import { summaryModelMissing, summaryPlan } from "../src/contract/generation-models";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const models:Model[] = [
  {provider:"fixture",model:"mock",levels:["off","medium","high"]},
  {provider:"second",model:"text",levels:["low","medium"]},
  {provider:"fixture",model:"vision",vision:true,levels:["low","medium"]},
  {provider:"second",model:"image",vision:true,levels:["low"]},
];
const summary = {summaryProvider:"fixture",summaryModel:"mock",summaryThinking:"high",summaryFallbackProvider:"second",summaryFallbackModel:"text"} as const;
const vision = {imageProvider:"fixture",imageModel:"vision",imageFallbackProvider:"second",imageFallbackModel:"image"};

function setup({store,id}:LibraryFixture, respond:(request:Completion)=>string | Promise<string>) {
  const calls:Completion[] = [];
  const {service,provider} = assistantService(store,async request=>{
    calls.push(request);
    return respond(request);
  });
  provider.models = async ()=>models;
  store.preferences.save({...store.preferences.read(),...summary,...vision});
  const api = service.requests(key=>store.requireMeeting(key));
  const generate = ()=>api.generate({id,operation:"summary",prompt:"詳しく",base:store.documents.current({id,kind:"summary"})});
  return {api,generate,calls,provider,service};
}

test("an empty catalog stops before either model receives any input",async()=>{
  using fixture = new LibraryFixture();
  const {provider,calls,generate} = setup(fixture,()=>"unexpected");
  provider.models = async()=>[];
  await expect(generate()).rejects.toThrow("利用できるモデル");
  expect(calls).toHaveLength(0);
});

test("without a summary model, summaries report it instead of using the chat default",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {calls,generate} = setup(fixture,()=>"unexpected");
  store.preferences.save({...store.preferences.read(),summaryProvider:"",summaryModel:"",summaryThinking:"",summaryFallbackProvider:"",summaryFallbackModel:""});
  expect(store.preferences.read()).toMatchObject({provider:"fixture",model:"mock"});
  expect(summaryPlan(store.preferences.read()).primary.model).toBe("");
  await expect(generate()).rejects.toThrow(summaryModelMissing);
  expect(calls).toHaveLength(0);
});

test("one fallback gets identical input, resolves effort and keeps provenance through undo and backup",async()=>{
  using fixture = new LibraryFixture();
  const {store,id,root} = fixture;
  const {calls,generate} = setup(fixture,input=>input.model==="mock" ? "# 会議\n![](image)\n___" : "合意した内容");
  const generated = await generate();
  expect(calls.map(({model,thinking})=>[model,thinking])).toEqual([["mock","high"],["text","medium"]]);
  expect(calls[1]).toMatchObject({system:calls[0]!.system,prompt:calls[0]!.prompt,provider:"second"});
  const key = {id,kind:"summary"} as const;
  const source = store.documents.read(key).source;
  expect(source).toMatchObject({provider:"second",model:"text",thinking:"medium",requested:{provider:"fixture",model:"mock",thinking:"high"}});
  const edit = store.documents.save({...key,base:generated,body:"修正"});
  expect(store.documents.save({...key,base:edit.current,restoreFrom:generated,body:"合意した内容"}).source).toEqual(source);
  const backup = await store.backups.create();
  await store.backups.restore(backup);
  const copied = store.library.search({query:"合意した内容"}).items.find(item=>item.id!==id)!;
  expect(store.documents.read({...key,id:copied.id}).source).toEqual(source);
  const snapshot = backupFixture(root,backup);
  expect((await snapshot.manifest.json()).format).toBe(12);
  await snapshot.downgrade(6);
  await store.backups.restore(backup);
  const previous = store.library.search({query:"合意した内容"}).items.find(item=>item.id!==id && item.id!==copied.id)!;
  const legacy=store.documents.read({...key,id:previous.id}).source;
  expect(legacy?.requested).toBeUndefined();
  expect(legacy?.thinking).toBe("medium");
  await snapshot.downgrade(5);
  await store.backups.restore(backup);
  const older = store.library.search({query:"合意した内容"}).items.find(item=>![id,copied.id,previous.id].includes(item.id))!;
  expect(store.documents.read({...key,id:older.id}).source?.thinking).toBeUndefined();
});

test.each(["both failed","missing body","no fallback","cancel","runtime","account","edit","settings","trash"])(
  "preserve the previous summary and do not retransmit unnecessarily: %s",async mode=>{
    using fixture = new LibraryFixture();
    const {store,id} = fixture;
    const key = {id,kind:"summary"} as const;
    const previous = store.documents.save({...key,base:null,body:"保存済み"});
    const {api,generate,calls,provider,service} = setup(fixture,()=>{
      if (mode==="cancel") api.interrupt({id,runId:service.state(id).generationRunId!});
      if (mode==="runtime") throw new Error("worker unavailable");
      if (mode==="account") Object.assign(provider,{accountRevision:1});
      if (mode==="edit") store.edit({id,title:"変更",note:"内容"});
      if (mode==="settings") store.preferences.save({...store.preferences.read(),summaryFallbackProvider:"",summaryFallbackModel:""});
      if (mode==="trash") store.library.organize({id,trashed:true});
      if (mode==="missing body") return " \n---- ";
      throw new ModelFailure("fixture");
    });
    if (mode==="no fallback") store.preferences.save({...store.preferences.read(),summaryFallbackProvider:"",summaryFallbackModel:""});
    await expect(generate()).rejects.toThrow();
    expect(calls.map(call=>call.model)).toEqual(["both failed","missing body"].includes(mode) ? ["mock","text"] : ["mock"]);
    expect(store.documents.read(key)).toEqual(previous);
  });

test("only the image destinations confirmed by the user receive the cropped image, once each",async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {generate,calls} = setup(fixture,request=>{
    if (request.model==="vision") throw new ModelFailure("sign-in required");
    if (request.images) return '{"indices":[1],"descriptions":["画像の説明"]}';
    return request.model==="mock" ? "会議の要点" : "画像の説明";
  });
  const shot=store.addShot(id,new Uint8Array([1,2]),2000);
  store.editImage(id,shot,0,{left:0,right:0.5,top:0,bottom:1},new Uint8Array([3]),"切抜");
  store.preferences.save({...store.preferences.read(),summaryImages:true});
  await generate();
  expect(calls.map(call=>[call.model,call.images,call.thinking])).toEqual([
    ["vision",["Aw=="],"medium"],["image",["Aw=="],"low"],["mock",undefined,"high"],
  ]);
  expect(calls[2]!.prompt).toContain("画像の説明");
  expect(store.shots(id)[0]?.caption).toBeFalsy();
});

test("a changed crop or sharing configuration prevents a second image send",async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const shot = store.addShot(id,new Uint8Array([1]),2000);
  const {calls,generate,service} = setup(fixture,()=>{
    store.documents.annotate({id,shot,caption:"",hidden:true});
    throw new ModelFailure("rejected");
  });
  store.preferences.save({...store.preferences.read(),summaryImages:true});
  const initial = store.preferences.recording();
  await expect(generate()).rejects.toThrow("画像");
  store.documents.annotate({id,shot,caption:"",hidden:false});
  store.preferences.save({...store.preferences.read(),imageFallbackProvider:"",imageFallbackModel:""});
  service.afterTranscript(id,initial);
  await Bun.sleep(0);
  expect(calls.map(call=>call.model)).toEqual(["vision","mock","text"]);
  expect(calls.slice(1).every(call=>!call.images && !call.image)).toBeTrue();
});
