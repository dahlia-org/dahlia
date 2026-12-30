import { expect, test } from "bun:test";
import { ModelFailure, type Completion } from "../src/contract/provider";
import { generationModels } from "../src/main/generation-models";
import { summaryImages } from "../src/main/summary-images";
import { selectedDescriptions } from "../src/main/summary-image-selection";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

function setup({store,id}:LibraryFixture,recognize=(count:number)=>JSON.stringify({indices:[count],descriptions:["資料"]})) {
  const calls:Completion[]=[];
  const {service,provider}=assistantService(store,async input=>{
    calls.push(input);
    return input.images ? recognize(input.images.length) : "要約";
  });
  const api=service.requests(key=>store.requireMeeting(key));
  store.preferences.save({...store.preferences.read(),imageProvider:"fixture",imageModel:"vision",summaryImages:true});
  const generate=(revision:string,included:string[])=>api.generate({id,operation:"summary",base:null,prompt:"",imageSelection:{revision,included}});
  const add=(value:number,created=value*1000)=>store.addShot(id,new Uint8Array([value]),created);
  return {calls,provider,api,generate,add};
}

test("review is local and bounds previews and generation to the same chronological sample",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {api,generate,calls,add}=setup(fixture);
  const hidden=add(1), captioned=add(2);
  store.documents.annotate({id,shot:hidden,caption:"",hidden:true});
  store.documents.annotate({id,shot:captioned,caption:"保存した説明",hidden:false});
  const shots=Array.from({length:14},(_,index)=>add(index+3));
  store.editImage(id,shots[0]!,0,{left:0,top:0,right:0.5,bottom:1},new Uint8Array([42]),"");
  const foreign=store.addShot(other,new Uint8Array([15]),2000);
  const review=await api.reviewSummaryImages({id});
  const {revision}=review;
  const candidates=review.candidates.map(shot=>shot.id);
  expect(review).toMatchObject({eligible:14,captions:1,vision:{primary:{model:"vision"}},summary:{primary:{model:"mock"}}});
  expect(candidates).toHaveLength(8);
  expect(candidates[0]).toBe(shots[0]);
  expect(candidates.at(-1)).toBe(shots.at(-1));
  expect(await api.previewSummaryImage({id,shot:shots[0]!,revision})).toBe("Kg==");
  for (const shot of [foreign,hidden,captioned,shots.find(item=>!candidates.includes(item))!]) {
    await expect(api.previewSummaryImage({id,shot,revision})).rejects.toThrow();
    await expect(generate(revision,[shot])).rejects.toThrow();
  }
  await expect(generate(revision,[shots[0]!,shots[0]!])).rejects.toThrow();
  expect(calls).toHaveLength(0);
  await generate(revision,[shots.at(-1)!,shots[0]!]);
  expect(calls.map(call=>call.images)).toEqual([["Kg==","EA=="],undefined]);
  expect(calls[1]?.prompt).toContain("保存した説明");
  expect(JSON.parse(calls[1]!.prompt).context.screenshotDescriptions).toEqual([`1970-01-01T00:00:16.000Z · dahlia://images/${shots.at(-1)} · 資料`]);
  expect(store.shots(id).filter(shot=>shot.hidden).map(shot=>shot.id)).toEqual([hidden]);
});

test.each(["crop","hide","caption","add","vision","fallback","summary","account","disable","trash"])("review invalidates both preview and delivery on %s",async change=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {api,generate,calls,add,provider}=setup(fixture);
  const shot=add(1);
  const {revision}=await api.reviewSummaryImages({id});
  const settings=store.preferences.read();
  switch (change) {
    case "crop": store.editImage(id,shot,0,{left:0,top:0,right:0.5,bottom:1},new Uint8Array([99]),""); break;
    case "hide": store.documents.annotate({id,shot,hidden:true,caption:""}); break;
    case "caption": store.documents.annotate({id,shot,hidden:false,caption:"新しい説明"}); break;
    case "add": add(2); break;
    case "vision": store.preferences.save({...settings,imageModel:"another"}); break;
    case "fallback": store.preferences.save({...settings,imageFallbackProvider:"test",imageFallbackModel:"special"}); break;
    case "summary": store.preferences.save({...settings,summaryProvider:"test",summaryModel:"special"}); break;
    case "account": Object.assign(provider,{accountRevision:1}); break;
    case "disable": store.preferences.save({...settings,summaryImages:false}); break;
    case "trash": store.library.organize({id,trashed:true}); break;
  }
  await expect(api.previewSummaryImage({id,shot,revision})).rejects.toThrow();
  await expect(generate(revision,[shot])).rejects.toThrow();
  expect(calls).toHaveLength(0);
  expect(store.documents.current({id,kind:"summary"})).toBeNull();
});

test("clearing the list sends only text for this generation, without changing preferences",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {api,generate,calls,add}=setup(fixture);
  const shot=add(1);
  const {revision}=await api.reviewSummaryImages({id});
  await generate(revision,[]);
  expect(calls.map(input=>input.model)).toEqual(["mock"]);
  expect(calls[0]?.images).toBeUndefined();
  expect((await api.reviewSummaryImages({id})).candidates[0]?.id).toBe(shot);
  expect(store.preferences.read().summaryImages).toBeTrue();
});

test("enabling images cannot change a text-only request after review",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {api,generate,calls,add}=setup(fixture);
  const settings=store.preferences.read();
  add(1);
  store.preferences.save({...settings,summaryImages:false});
  const {revision,candidates}=await api.reviewSummaryImages({id});
  expect(candidates).toEqual([]);
  store.preferences.save(settings);
  await expect(generate(revision,[])).rejects.toThrow();
  expect(calls).toHaveLength(0);
});

test("matching JPEGs keep their last occurrence and invalid selections do not leak into the summary",async()=>{
  using fixture=new LibraryFixture();
  const {id}=fixture;
  const {api,generate,calls,add}=setup(fixture,count=>count===4 ? '{"indices":[0],"descriptions":["invalid"]}' : '{"indices":[],"descriptions":[]}');
  const shots=[add(1),add(2),add(1,3000),add(4),add(5),add(6)];
  const {revision}=await api.reviewSummaryImages({id});
  await generate(revision,shots);
  expect(calls.map(input=>input.images)).toEqual([["Ag==","AQ==","BA==","BQ=="],["Bg=="],undefined]);
  expect(calls[0]?.prompt).toContain("2: 1970-01-01T00:00:03.000Z");
  expect(JSON.parse(calls[2]!.prompt).context.screenshotDescriptions).toEqual([]);
  expect(fixture.store.documents.read({id,kind:"summary"}).source?.images).toEqual({total:5,described:0,failed:4,timedOut:0});
});

test("the model can select distinct material only by valid one-based positions",()=>{
  const times=["first","second","last"];
  expect(selectedDescriptions('```json\n{"indices":[3,1,1],"descriptions":["Table","Goals","Repeated"]}\n```',times))
    .toEqual(["first · Goals","last · Table"]);
  expect(selectedDescriptions('{"indices":[],"descriptions":[]}',times)).toEqual([]);
  for (const invalid of ["{","[]","plain text",'{"indices":[]}', '{"indices":[],"descriptions":["bad"]}',
    '{"indices":[1,2],"descriptions":["Only one"]}',...[-1,0,4,1.5,"1"].map(index=>JSON.stringify({indices:[index],descriptions:["bad"]}))]) {
    expect(()=>selectedDescriptions(invalid,times)).toThrow(ModelFailure);
  }
});

test.each(["timeout","cancel","invalid","failure","nothing"])("second image group %s never loses the first group's valid results",async mode=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const deadline=new AbortController();
  const user=new AbortController();
  const {provider,add,calls}=setup(fixture,count=>{
    if (count===4) return '{"indices":[2],"descriptions":["資料"]}';
    if (mode==="timeout") deadline.abort();
    if (mode==="cancel") {user.abort();deadline.abort();}
    if (mode==="failure") throw new ModelFailure("incomplete");
    return mode==="invalid" ? "refused" : '{"indices":[],"descriptions":[]}';
  });
  const shots=Array.from({length:6},(_,index)=>add(index+1));
  const images=summaryImages(store,id,store.preferences.read(),user.signal);
  const result=images.describe(generationModels(provider,user.signal,images.validate),{preview:async jpeg=>Buffer.from(jpeg).toString("base64")},deadline.signal);
  if (mode==="cancel") await expect(result).rejects.toThrow();
  else expect(await result).toEqual({descriptions:[`1970-01-01T00:00:02.000Z · dahlia://images/${shots[1]} · 資料`],coverage:{total:6,described:1,
    failed:mode==="failure" || mode==="invalid" ? 2 : 0,timedOut:mode==="timeout" ? 2 : 0}});
  expect(calls).toHaveLength(2);
  expect(store.shots(id)).toHaveLength(6);
});

test("only a malformed image answer uses the approved fallback, and only coverage is archived",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  let attempts=0;
  const {provider,add,calls,api,generate}=setup(fixture,()=>++attempts===1 ? "not a selection" : '{"indices":[1],"descriptions":["資料の説明"]}');
  provider.models=async()=>[{provider:"fixture",model:"vision",vision:true},{provider:"fixture",model:"backup",vision:true},{provider:"fixture",model:"mock"}];
  store.preferences.save({...store.preferences.read(),imageFallbackProvider:"fixture",imageFallbackModel:"backup"});
  const shot=add(1);
  const {revision}=await api.reviewSummaryImages({id});
  await generate(revision,[shot]);
  expect(calls.map(input=>[input.model,input.images])).toEqual([["vision",["AQ=="]],["backup",["AQ=="]],["mock",undefined]]);
  expect(calls[2]?.prompt).toContain("資料の説明");
  const page=store.documents.read({id,kind:"summary"});
  expect(page.source?.images).toEqual({total:1,described:1,failed:0,timedOut:0});
  expect(JSON.stringify(page.source)).not.toContain("資料の説明");
  await store.backups.restore(await store.backups.create());
  const copy=store.library.search({query:"要約"}).items.find(item=>item.id!==id)!;
  expect(store.documents.read({id:copy.id,kind:"summary"}).source).toEqual(page.source);
});
