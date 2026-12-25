import { expect, setSystemTime, test } from "bun:test";
import { backupFixture } from "./fixtures/backup";
import { ModelUnavailable, RuntimeUnavailable, type Completion, type Model } from "../src/contract/provider";
import { CaptureAnalysis } from "../src/main/image-analysis";
import { Images } from "../src/main/images";
import { updateDraft } from "../src/ui/settings/preference-draft";
import { LibraryFixture } from "./fixtures/library";

const vision={imageProvider:"fixture",imageModel:"vision"};
const fallback={imageFallbackProvider:"fixture",imageFallbackModel:"backup"};
const crop={left:0,top:0,right:0.5,bottom:1};
const frame=()=>({created:Date.now(),image:Uint8Array.of(1),edit:{crop,image:Uint8Array.of(2)}});
const result=JSON.stringify({ocr:"端末\n追加の文字\n追加の文字",caption:"自動の説明"});
const catalog:Model[]=["vision","backup"].map(model=>({provider:"fixture",model,vision:true,levels:["low"]}));

function enable({store}:LibraryFixture,alternate=false) {
  store.preferences.save({...store.preferences.read(),...vision,...alternate && fallback,analyzeCaptures:true},"account");
}

function runner({store,id}:LibraryFixture,reply:(input:Completion,signal:AbortSignal)=>Promise<string>=async()=>result) {
  const inputs:Completion[]=[], device:number[]=[];
  const runtime={connectionId:"account",accountRevision:0,models:async()=>catalog,
    complete:async(input:Completion,signal:AbortSignal)=>{
      input.beforeSend?.();
      inputs.push(input);
      return reply(input,signal);
    }};
  const analysis=new CaptureAnalysis(store,runtime,{preview:async bytes=>Buffer.from(bytes).toString("base64")});
  const images=new Images(store,{analyze:async bytes=>{
    device.push(bytes[0]!);
    return {image:null,text:"端末"};
  }},()=>{},analysis);
  const shot=()=>store.shots(id)[0]!;
  images.refresh(true);
  return {images,runtime,inputs,device,shot,[Symbol.dispose]:()=>images.shutdown()};
}

async function until(done:()=>boolean) {
  const limit=performance.now()+2000;
  while (!done()) {
    if (performance.now()>limit) throw new Error("Screenshot job did not reach the expected state");
    await Bun.sleep(5);
  }
}

test("only captures made after explicit consent on the selected connection go to the model",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  expect(store.preferences.read().analyzeCaptures).toBe(false);
  store.saveCapture(id,frame(),"account");
  store.preferences.save({...store.preferences.read(),...vision,summaryImages:true,liveCanvas:true});
  store.saveCapture(id,frame(),"account");
  expect(()=>store.preferences.save({...store.preferences.read(),analyzeCaptures:true})).toThrow("接続");
  enable(fixture);
  const imported=store.addShot(id,Uint8Array.of(3),Date.now());
  store.saveCapture(id,{...frame(),created:1},"account");
  store.saveCapture(id,frame(),"different");
  store.saveCapture(id,frame());
  const shot=store.saveCapture(id,frame(),"account");
  using worker=runner(fixture);
  await until(()=>store.shots(id).every(item=>!item.processing));
  expect(worker.device).toEqual([2,2,2,2,2,2]);
  expect(worker.inputs).toHaveLength(1);
  expect(worker.inputs[0]).toMatchObject({image:"Ag==",model:"vision",thinking:"low",background:true});
  expect(worker.inputs[0]?.tools).toBeUndefined();
  expect(worker.inputs[0]?.external).toBeUndefined();
  expect(store.imageText(id,imported)).toBe("");
  expect(store.imageText(id,shot)).toBe("端末\n追加の文字");
  expect(worker.shot()).toMatchObject({id:shot,version:1,caption:"自動の説明",analysis:{provider:"fixture",model:"vision",caption:true}});
  expect(store.library.search({query:"追加の文字"}).items[0]?.matched).toBe("image");
  expect(store.library.search({query:"追加の文字"},"published").items).toHaveLength(0);
  store.editImage(id,shot,1,{bottom:1,top:0,left:0,right:0.5},Uint8Array.of(2),"再認識");
  expect(store.imageText(id,shot)).toBe("再認識\n端末\n追加の文字");
  store.documents.annotate({id,shot,caption:"手動の説明",hidden:false});
  expect(worker.shot().analysis?.caption).toBe(false);
  worker.images.removeAnalysis({id,shot,version:2});
  expect(worker.shot().caption).toBe("手動の説明");
  expect(store.imageText(id,shot)).toBe("再認識");
  expect(store.library.search({query:"追加の文字"}).items).toHaveLength(0);
  expect(worker.shot().analysis).toBeUndefined();
});

test("strict model output falls back only to the configured model and crop changes invalidate the result",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture,true);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  using worker=runner(fixture,async input=>input.model==="vision" ? JSON.stringify({caption:"無効",ocr:"不正",extra:true}) : result);
  await until(()=>!worker.shot().processing);
  expect(worker.inputs.map(input=>[input.model,input.image])).toEqual([["vision","Ag=="],["backup","Ag=="]]);
  expect(worker.shot().analysis?.model).toBe("backup");
  expect(store.imageText(id,shot)).not.toContain("不正");
  expect(updateDraft(store.preferences.read(),{imageFallbackModel:"",imageFallbackProvider:""}).analyzeCaptures).toBe(false);
  expect(updateDraft(store.preferences.read(),{imageModel:"replacement"}).analyzeCaptures).toBe(false);
  store.editImage(id,shot,1,null,null,"原画");
  expect(worker.shot().analysis).toBeUndefined();
  expect(worker.shot().caption).toBe("");
  expect(store.imageText(id,shot)).toBe("原画");
});

for (const reason of ["empty catalog","missing runtime"]) test(reason+" waits for manual image retry without sending to fallback",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture,true);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  using worker=runner(fixture);
  worker.runtime.models=async()=>{
    if (reason==="empty catalog") return [];
    throw new RuntimeUnavailable();
  };
  await until(()=>worker.shot().processing?.status==="waiting");
  expect(worker.shot().processing?.attempts).toBe(0);
  expect(worker.inputs).toHaveLength(0);
  worker.runtime.models=async()=>catalog;
  worker.images.control({id,shot,version:1,token:worker.shot().processing!.token,action:"retry"});
  await until(()=>!worker.shot().processing);
  expect(worker.inputs.map(input=>input.model)).toEqual(["vision"]);
});

test("unavailable models wait without charging a failure and only the current retry can send",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  let available=false;
  using worker=runner(fixture,async()=>{
    if (!available) throw new ModelUnavailable();
    return result;
  });
  await until(()=>worker.shot().processing?.status==="waiting");
  expect(worker.shot().processing).toMatchObject({attempts:0,automatic:true,stage:"model"});
  const command={id,shot,version:1,token:worker.shot().processing!.token};
  expect(JSON.stringify(worker.shot())).not.toContain("account");
  expect(()=>worker.images.control({...command,id:fixture.other,action:"retry"})).toThrow();
  available=true;
  worker.images.control({...command,action:"retry"});
  expect(()=>worker.images.control({...command,action:"stop"})).toThrow();
  await until(()=>!worker.shot().processing);
  expect(worker.inputs).toHaveLength(2);
  expect(worker.shot().caption).toBe("自動の説明");
});

test("malformed replies are not saved, do not block later jobs and stop after five attempts",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  try {
    setSystemTime(2_000_000_000_000);
    enable(fixture);
    const shot=store.saveCapture(id,frame(),"account");
    const next=store.saveCapture(id,{...frame(),edit:undefined},"account");
    using worker=runner(fixture,async input=>input.image==="AQ==" ? result : "not JSON");
    const current=()=>store.shots(id).find(item=>item.id===shot)!;
    await until(()=>!!worker.shot().analysis);
    expect(worker.shot().id).toBe(next);
    for (const attempts of [1,2,3,4]) {
      await until(()=>current().processing?.attempts===attempts);
      expect(current().processing?.status).toBe("queued");
      setSystemTime(Date.now()+310_000);
      worker.images.refresh();
    }
    await until(()=>current().processing?.status==="failed");
    expect(worker.inputs).toHaveLength(6);
    expect(current().caption).toBe("");
    expect(store.imageText(id,shot)).toBe("端末");
    worker.images.control({id,shot,version:1,token:current().processing!.token,action:"stop"});
    expect(current().processing).toBeUndefined();
  } finally { setSystemTime(); }
});

test.each(["stop","disable","model","connection","annotate","crop","trash"])("%s invalidates an in-flight request before fallback or commit",async action=>{
  using fixture=new LibraryFixture();
  enable(fixture,true);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  const pending=Promise.withResolvers<string>();
  using worker=runner(fixture,()=>pending.promise);
  await until(()=>worker.inputs.length===1);
  const target={id,shot,version:1};
  try {
    switch (action) {
      case "stop": worker.images.control({...target,token:worker.shot().processing!.token,action:"stop"}); break;
      case "disable": store.preferences.save({...store.preferences.read(),analyzeCaptures:false}); break;
      case "model": store.preferences.save({...store.preferences.read(),imageModel:"different"},"account"); break;
      case "connection": worker.runtime.connectionId="different"; break;
      case "annotate": store.documents.annotate({id,shot,hidden:false,caption:"ユーザーの説明"}); break;
      case "crop": store.editImage(id,shot,1,null,null,"原画"); break;
      case "trash": store.library.organize({id,trashed:true}); break;
    }
    expect(()=>worker.inputs[0]!.beforeSend!()).toThrow();
    worker.images.refresh(true);
  } finally { pending.resolve(action==="stop" ? "invalid" : result); }
  await until(()=>!worker.images.processing);
  if (action==="trash") store.library.organize({id,trashed:false});
  expect(worker.inputs).toHaveLength(1);
  expect(worker.shot().processing).toBeUndefined();
  expect(worker.shot().analysis).toBeUndefined();
  expect(worker.shot().caption).toBe(action==="annotate" ? "ユーザーの説明" : "");
  expect(store.imageText(id,shot)).toBe(action==="crop" ? "原画" : "端末");
});

test("turning off sharing during device recognition is final for that capture even after turning it back on",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  const local=store.imageJobs.claim("device")!;
  store.preferences.save({...store.preferences.read(),analyzeCaptures:false});
  enable(fixture);
  store.imageJobs.recognized(local,"保存済み");
  expect(store.imageText(id,shot)).toBe("保存済み");
  expect(store.imageJobs.claim("model")).toBeNull();
  store.saveCapture(id,frame(),"account");
  const reopened=fixture.reopen("different");
  expect(reopened.preferences.read().analyzeCaptures).toBe(false);
  expect(reopened.shots(id)[0]?.processing?.automatic).toBe(false);
});

test("startup keeps pending OCR and existing descriptions but revokes both image uploads on the same account",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  store.preferences.save({...store.preferences.read(),...vision,summaryImages:true,analyzeCaptures:true},"account");
  const previous=store.addShot(id,Uint8Array.of(3),1000);
  store.documents.annotate({id,shot:previous,caption:"保存済み",hidden:false});
  const shot=store.saveCapture(id,frame(),"account");
  expect(store.shots(id)[0]?.processing?.automatic).toBe(true);
  const reopened=fixture.reopen("account");
  expect(reopened.preferences.read()).toMatchObject({analyzeCaptures:false,summaryImages:false,imageModel:"vision"});
  using run=runner(fixture);
  await until(()=>run.shot().recognized && !run.images.processing);
  expect(run.inputs).toEqual([]);
  expect(reopened.imageText(id,shot)).toBe("端末");
  expect(reopened.shots(id).find(item=>item.id===previous)?.caption).toBe("保存済み");
});

test("a stopped app cannot write results after close or silently replay an interrupted upload",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture);
  const {store,id}=fixture;
  store.saveCapture(id,frame(),"account");
  const pending=Promise.withResolvers<string>();
  using first=runner(fixture,()=>pending.promise);
  await until(()=>first.inputs.length===1);
  first.images.shutdown();
  fixture.reopen("account");
  pending.resolve(result);
  await until(()=>!first.images.processing);
  using second=runner(fixture);
  expect(second.shot().processing).toBeUndefined();
  expect(fixture.store.preferences.read()).toMatchObject({summaryImages:false,analyzeCaptures:false});
  expect(fixture.store.imageJobs.claim("model")).toBeNull();
  expect(second.inputs).toEqual([]);
  expect(second.device).toEqual([]);
});

test("a failed manual edit cancels the pending upload, notifies the view and preserves the old image",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture);
  const {store,id}=fixture;
  const shot=store.saveCapture(id,frame(),"account");
  store.imageJobs.recognized(store.imageJobs.claim("device")!,"端末");
  const changed:string[]=[];
  const images=new Images(store,{analyze:async()=>{throw new Error("edit failed");}},value=>changed.push(value));
  await expect(images.edit({id,shot,version:1,crop:null})).rejects.toThrow("edit failed");
  expect(changed).toEqual([id]);
  expect(store.shots(id)[0]?.processing).toBeUndefined();
  expect([...store.imageBytes(id,shot)]).toEqual([2]);
  expect(store.imageText(id,shot)).toBe("端末");
});

test("backups preserve removable results but never consent or jobs, including when importing older archives",async()=>{
  using fixture=new LibraryFixture();
  enable(fixture);
  const {store,id,root}=fixture;
  store.saveCapture(id,frame(),"account");
  store.imageJobs.recognized(store.imageJobs.claim("device")!,"端末");
  store.imageAnalysis.save(store.imageJobs.claim("model")!,catalog[0]!,JSON.parse(result));
  store.saveCapture(id,frame(),"account");
  const generation=await store.backups.create();
  store.preferences.save({...store.preferences.read(),analyzeCaptures:false});
  await store.backups.restore(generation);
  const copy=store.library.search({query:"追加の文字"}).items.find(item=>item.id!==id)!.id;
  const shots=store.shots(copy);
  expect(shots.every(item=>!item.processing)).toBe(true);
  expect(store.preferences.read().analyzeCaptures).toBe(false);
  const analyzed=shots.find(item=>item.analysis)!;
  store.imageAnalysis.remove({id:copy,shot:analyzed.id,version:analyzed.version});
  expect(store.shots(copy).every(item=>!item.caption)).toBe(true);
  expect(store.imageText(copy,analyzed.id)).toBe("端末");
  await backupFixture(root,generation).downgrade(7);
  await store.backups.restore(generation);
  const older=store.library.search({query:"追加の文字"}).items.find(item=>item.id!==id)!.id;
  expect(store.shots(older).every(item=>!item.processing && !item.analysis)).toBe(true);
});
