import { expect, test } from "bun:test";
import { newDraftAddress } from "../src/contract/chat-draft";
import { exampleCanvas } from "../src/contract/canvas";
import { canvasLink, canvasMeeting } from "../src/contract/canvas-link";
import type { Completion } from "../src/contract/provider";
import { saveCanvas } from "../src/main/canvas-board";
import { libraryRequests } from "../src/main/library";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

const body=JSON.stringify(exampleCanvas);
const invalid=JSON.stringify({...exampleCanvas,edges:[{id:"next",from:"topic",to:"missing"}]});

test("Canvas links target only a local meeting, with UUID or canonical Swift TypeID",()=>{
  const id=crypto.randomUUID();
  const link=canvasLink(id);
  expect(canvasMeeting(link)).toBe(id);
  expect(canvasMeeting(link.replace(id,id.toUpperCase()))).toBe(id);
  expect(canvasMeeting(link.replace(id,"mtg_00000000000000000000000001"))).toBe("00000000-0000-0000-0000-000000000001");
  expect(canvasMeeting(link.replace(id,"mtg_7zzzzzzzzzzzzzzzzzzzzzzzzz"))).toBe("ffffffff-ffff-ffff-ffff-ffffffffffff");
  for (const url of [link+"/",link+"?redirect=1",link+"#fragment",link.replace("-bun",""),link.replace("meetings","other@meetings"),
    link.replace(id,"mtg_80000000000000000000000000"),link.replace(id,"mtg_0000000000000000000000000i"),link.replace(id,"%2f"+id)]) {
    expect(canvasMeeting(url)).toBeUndefined();
  }
});

test("Canvas deletion checks the confirmed version, leaves summaries and other diagrams and survives reopening",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const key={id,kind:"canvas"} as const;
  const events:unknown[]=[];
  let drawing=false;
  const api=libraryRequests(store,new Meetings(store,new Media("unused"),()=>{}),change=>events.push(change),()=>drawing);
  store.documents.save({id:other,kind:"canvas",base:null,body});
  store.documents.save({id,kind:"summary",base:null,body:"保護"});
  const first=await api.saveDocument({...key,base:null,body});
  const second=await api.saveDocument({...key,base:first.current,body:body.replace("Topic","Agenda")});
  expect(()=>api.deleteCanvas({id,base:first.current!})).toThrow();
  const deletion={id,base:second.current!};
  drawing=true;
  expect(()=>api.deleteCanvas(deletion)).toThrow();
  drawing=false;
  store.library.organize({id,trashed:true});
  expect(()=>api.deleteCanvas(deletion)).toThrow();
  store.library.organize({id,trashed:false});
  expect(store.documents.read(key).history).toHaveLength(2);
  await api.deleteCanvas(deletion);
  expect(events).toEqual(Array(3).fill({kind:"canvas",id}));
  const reopened=fixture.reopen();
  expect(reopened.documents.read(key)).toEqual({current:null,history:[],body:""});
  expect(reopened.documents.read({id,kind:"summary"}).body).toBe("保護");
  expect(reopened.documents.read({...key,id:other}).body).toBe(body);
  expect((await saveCanvas(reopened,{...key,base:null,body},"manual")).history).toHaveLength(1);
});

test("Canvas validation rejects bad edges, concurrent edits, and replacing invalid boards except explicit history restoration",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const key={id,kind:"canvas"} as const;
  await expect(saveCanvas(store,{...key,base:null,body:invalid},"chat")).rejects.toThrow();
  const pending=saveCanvas(store,{...key,base:null,body},"chat");
  const first=store.documents.save({...key,base:null,body});
  await expect(pending).rejects.toThrow("変更");
  const broken=store.documents.save({...key,base:first.current,body:invalid});
  const edit={...key,base:broken.current,body};
  await expect(saveCanvas(store,edit,"chat")).rejects.toThrow();
  expect(store.documents.read(key)).toEqual(broken);
  const restored=await saveCanvas(store,{...edit,restoreFrom:first.currentVersion},"編集");
  expect(restored.body).toBe(body);
  expect(restored.history).toHaveLength(3);
});

for (const mode of ["chat","direct"] as const) {
  test(`Canvas ${mode} discloses and pins the recent model over a legacy Pi default`,async()=>{
    using fixture=new LibraryFixture();
    const {store,id}=fixture;
    const calls:Completion[]=[];
    const {service}=assistantService(store,async request=>{calls.push(request);return body;});
    const api=service.requests(key=>store.requireMeeting(key));
    const previous=service.canvasDestination!;
    const choice={provider:"test",model:"special"};
    store.assistant.saveChatModel({id,thread:newDraftAddress()},choice);
    const expected=service.canvasDestination!;
    expect(expected).toMatchObject(choice);
    expect(store.preferences.read().model).toBe(previous.model);
    const send=(destination:typeof expected)=>mode==="chat"
      ? api.createCanvas({id,prompt:"",expected:destination})
      : api.generate({id,operation:"canvas",base:null,prompt:"",expected:destination});
    await expect(send(previous)).rejects.toThrow("送信先");
    await expect(send({...expected,accountRevision:42})).rejects.toThrow("接続");
    const pending=send(expected);
    store.assistant.saveChatModel({id,thread:newDraftAddress()},previous);
    await expect(pending).rejects.toThrow("送信先");
    expect(calls).toBeEmpty();
    store.assistant.saveChatModel({id,thread:newDraftAddress()},choice);
    await send(expected);
    await waitFor(()=>service.busy,false);
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject(choice);
  });
}

function chatFixture({store}:LibraryFixture) {
  const started=Promise.withResolvers<Completion>();
  const finish=Promise.withResolvers<string>();
  const {service}=assistantService(store,async input=>{started.resolve(input);return finish.promise;});
  const api=service.requests(id=>store.requireMeeting(id));
  return {api,service,started:started.promise,async complete(){finish.resolve("OK");await waitFor(()=>service.busy,false);}};
}

test("Canvas creation opens a separate meeting chat, keeps the draft's permission, limits tools and saves once",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {api,service,started,complete}=chatFixture(fixture);
  const existing=store.assistant.append({id},undefined,"user","残す");
  const draft={id,thread:""};
  await api.setChatApproval({...draft,previous:"autoReview",mode:"ask"});
  const thread=await api.createCanvas({id,prompt:"予算を中心に"});
  expect(thread).not.toBe(existing);
  expect(service.state(id).creatingCanvasThread).toBe(thread);
  expect((await api.conversations(draft)).approval).toBe("ask");
  expect((await api.conversations({id,thread:existing})).messages.map(item=>item.body)).toEqual(["残す"]);
  await expect(api.createCanvas({id,prompt:""})).rejects.toThrow("進行中");
  const request=await started;
  expect(JSON.parse(request.prompt).request).toContain("予算を中心に");
  const tools=request.tools!;
  expect(tools.definitions.map(item=>item.name)).toEqual(["get_meeting_canvas","update_meeting_canvas"]);
  await expect(tools.execute("get_meeting_canvas",{meeting_id:other})).rejects.toThrow();
  await expect(tools.execute("update_meeting_canvas",{meeting_id:other,canvas:exampleCanvas})).rejects.toThrow();
  expect(JSON.parse(await tools.execute("get_meeting_canvas",{meeting_id:id}))).toMatchObject({revision:null,canvas_url:canvasLink(id)});
  const put=()=>tools.execute("update_meeting_canvas",{meeting_id:id,canvas:exampleCanvas});
  const saved=JSON.parse(await put());
  expect(saved.canvas_url).toBe(canvasLink(id));
  expect(store.documents.current({id,kind:"canvas"})).toBe(saved.revision);
  await expect(put()).rejects.toThrow();
  await complete();
  expect(service.state(id).creatingCanvasThread).toBeUndefined();
  expect(store.documents.current({id:other,kind:"canvas"})).toBeNull();
  await expect(api.createCanvas({id,prompt:""})).rejects.toThrow("変更");
});

for (const cause of ["cancel","model","trash","edit"] as const) {
  test(`Canvas creation rechecks ${cause} after compilation and cannot commit stale output`,async()=>{
    using fixture=new LibraryFixture();
    const {store,id}=fixture;
    const {api,started,complete}=chatFixture(fixture);
    const thread=await api.createCanvas({id,prompt:""});
    const runId=(await api.conversations({id,thread})).runId!;
    const {tools}=await started;
    const save=tools!.execute("update_meeting_canvas",{meeting_id:id,body,base:null});
    const key={id,kind:"canvas"} as const;
    if (cause==="cancel") await api.interrupt({id,thread,runId});
    if (cause==="model") store.preferences.save({...store.preferences.read(),model:"new"});
    if (cause==="trash") store.library.organize({id,trashed:true});
    if (cause==="edit") store.documents.save({...key,base:null,body:body.replace("Topic","Concurrent")});
    await expect(save).rejects.toThrow();
    await complete();
    expect(store.documents.read(key).body).toBe(cause==="edit" ? body.replace("Topic","Concurrent") : "");
  });
}

for (const grant of [undefined,true,"withCanvas"] as const) {
  test(`Personal chat search grant ${grant} keeps Canvas access separate`,async()=>{
    using fixture=new LibraryFixture();
    const {api,started,complete}=chatFixture(fixture);
    await api.sendChat({id:"",scope:"personal",prompt:"図を確認",searchMeetings:grant});
    const {tools}=await started;
    const names=tools!.definitions.map(item=>item.name);
    expect(names.includes("get_meeting_canvas")).toBe(grant==="withCanvas");
    expect(names.includes("update_meeting_canvas")).toBe(grant==="withCanvas");
    expect(names.includes("query_meetings")).toBe(!!grant);
    await complete();
  });
}
