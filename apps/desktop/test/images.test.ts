import { expect, test } from "bun:test";
import { Images } from "../src/main/images";
import { LibraryFixture } from "./fixtures/library";
import { assistantRequests } from "./fixtures/assistant";

test("batch deletion rejects foreign, duplicate or changed images and removes only selected image data",()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const first=store.saveCapture(id,{jpeg:Uint8Array.of(1),created:1000});
  const second=store.addShot(id,Uint8Array.of(2),2000);
  const keep=store.addShot(id,Uint8Array.of(3),3000);
  const foreign=store.addShot(other,Uint8Array.of(4),4000);
  store.documents.annotate({id,shot:second,caption:"対象画像",hidden:true});
  const job=store.imageJobs.claim("device")!;
  const remove=(target:string,version=0)=>store.documents.deleteShots({id,shots:[{id:first,version:0},{id:target,version}]});
  expect(()=>remove(foreign)).toThrow();
  expect(()=>remove(first)).toThrow();
  expect(()=>remove(second,1)).toThrow();
  expect(store.shots(id)).toHaveLength(3);
  expect(store.imageJobs.current(job)).toBeTrue();
  remove(second);
  expect(store.imageJobs.current(job)).toBeFalse();
  const reopened=fixture.reopen();
  expect(reopened.shots(id).map(shot=>shot.id)).toEqual([keep]);
  expect(reopened.shots(other).map(shot=>shot.id)).toEqual([foreign]);
  expect(()=>reopened.imageBytes(id,first,true)).toThrow();
  expect(()=>reopened.imageBytes(id,second)).toThrow();
});

test("automatic OCR runs serially and resumes uncommitted work after shutdown",async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const first = store.saveCapture(id,{jpeg:Uint8Array.of(1),created:1000});
  const second = store.saveCapture(id,{jpeg:Uint8Array.of(2),created:2000});
  const started:number[] = [];
  const entered=Promise.withResolvers<void>(), release = Promise.withResolvers<void>(), next = Promise.withResolvers<void>();
  const images = new Images(store,{analyze:async(bytes)=>{
    started.push(bytes[0]!);
    if (bytes[0] === 1) { entered.resolve(); await release.promise; }
    else next.resolve();
    return {jpeg:null,text:"認識済み"};
  }},()=>{});
  images.refresh(true);
  await entered.promise;
  expect(started).toEqual([1]);
  release.resolve();
  await next.promise;
  images.shutdown();
  await Bun.sleep(0);
  expect(started).toEqual([1,2]);
  expect(store.imageText(id,first)).toBe("認識済み");
  expect(store.details(id).shots[0]!.recognized).toBe(false);
  const reopened=fixture.reopen();
  expect(reopened.imageJobs.claim("device")?.shot).toBe(second);
});

test("edits retain the original, expose only current OCR and refuse stale cross-meeting writes",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const shot=store.addShot(id,new Uint8Array([1,2]),2000);
  const images=new Images(store,{analyze:async(original,crop)=>{
    expect([...original]).toEqual([1,2]);
    return crop ? {jpeg:Buffer.from([3]),text:"切抜"} : {jpeg:null,text:"原画"};
  }},()=>{});
  const edit = {id,shot,version:0,crop:{left:0,right:0.5,top:0,bottom:1}};
  await images.edit(edit);
  expect([...store.imageBytes(id,shot)]).toEqual([3]);
  expect(store.library.search({query:"切抜"}).items[0]?.matched).toBe("image");
  expect(store.library.search({query:"切抜"},"published").items).toHaveLength(0);
  await expect(images.edit(edit)).rejects.toThrow("変更");
  await expect(images.edit({...edit,id:other})).rejects.toThrow("画像");
  store.documents.annotate({id,shot,caption:"概要",hidden:true});
  expect(store.library.search({query:"切抜"}).items).toHaveLength(0);
  await images.edit({...edit,version:1,crop:null});
  expect(store.imageText(id,shot)).toBe("原画");
  expect([...store.imageBytes(id,shot)]).toEqual([1,2]);
});

test("image descriptions require the selected visible revision and never replace a caption automatically",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const images:string[]=[];
  const api=assistantRequests(store, async input=>{ images.push(input.image!); return "提案"; });
  const shot=store.addShot(id,new Uint8Array([1,2]),2000);
  store.editImage(id,shot,0,{left:0,right:0.5,top:0,bottom:1},new Uint8Array([3]),"切抜");
  const input={id,shot,version:1,provider:"fixture",model:"vision"};
  await expect(api.describeImage(input)).rejects.toThrow();
  store.preferences.save({...store.preferences.read(),imageProvider:"fixture",imageModel:"vision"});
  await expect(api.describeImage({...input,id:other})).rejects.toThrow();
  await expect(api.describeImage({...input,version:0})).rejects.toThrow();
  expect(await api.describeImage(input)).toBe("提案");
  expect(store.details(id).shots[0]?.caption).toBeFalsy();
  const pending=api.describeImage(input);
  api.stopDescription({id,shot});
  await expect(pending).rejects.toThrow();
  expect(images).toEqual(["Aw=="]);
  const sent=api.describeImage(input);
  await Promise.resolve();
  api.stopDescription({id,shot});
  await expect(sent).rejects.toThrow();
  store.documents.annotate({id,shot,caption:"概要",hidden:true});
  await expect(api.describeImage(input)).rejects.toThrow();
  store.documents.annotate({id,shot,caption:"概要",hidden:false});
  store.library.organize({id,trashed:true});
  await expect(api.describeImage(input)).rejects.toThrow();
  expect(images).toEqual(["Aw==","Aw=="]);
});
