import { expect, test } from "bun:test";
import { join } from "node:path";
import { readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { emptyMemory } from "../src/contract/assistant";
import { templates } from "../src/contract/agents";
import { reviewPath } from "../src/contract/agent-views";
import { Automation } from "../src/main/automation";
import { reviewChanges } from "../src/main/review-changes";
import type { Store } from "../src/storage/store";
import { nextRun } from "../src/storage/schedules";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture, testImage } from "./fixtures/library";

const start = new Date(2026,11,21,9).getTime();
const day = 86400000;
const template = templates[2];
const schedule = template.schedules[0];
const quiet = JSON.stringify({changes:[],report:null});
const report = {title:"確認待ち",body:"今日中に連絡"};

function setup(store:Store) {
  configureModel(store);
  const agent = store.assistant.saveAgent({id:"",name:template.name,soul:template.soul,skills:[...template.skills],memory:emptyMemory,
    dreaming:false,paused:false,revision:0,language:"日本語",...automaticModel});
  const id = store.tasks.schedule({...schedule,agent},start-1);
  return {agent,id,home:store.assistant.home(agent)};
}

function meeting(store:Store, created:number, summary?:string) {
  const id = crypto.randomUUID();
  store.materialize({id,title:`会議 ${created}`,created,note:"Personal note"});
  if (summary) store.documents.save({id,kind:"summary",base:null,body:summary});
  return id;
}

type Input = {list:string;today:string;meetings:{id:string;summary:string}[];draftReport:unknown};

test("a queued review never sends a summary moved to the trash",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent,home}=setup(store);
  const id=meeting(store,start-100,"Summary");
  let sent=false;
  const service=new Automation(store,{complete:async input=>{
    expect(input.background).toBe(true);
    store.library.organize({id,trashed:true});
    input.beforeSend?.();
    sent=true;
    return quiet;
  }},()=>"idle",()=>{},()=>{});
  await service.tick(start);
  expect(sent).toBe(false);
  expect(home.review().version).toBeNull();
  expect(store.tasks.inbox(agent).tasks[0]?.status).toBe("failed");
});

function runner(store:Store, complete:(input:Input)=>string|Promise<string> = () => quiet) {
  const inputs:Input[] = [];
  const notices:string[] = [];
  const service = new Automation(store,{complete:async input => {
    const parsed = JSON.parse(input.prompt);
    inputs.push(parsed);
    return complete(parsed);
  }},()=>"idle",()=>{},()=>notices.push("notice"));
  return {inputs,notices,service};
}

test.each(["before send","before checkpoint","another visible","structured"])("weekday review rechecks an image-only summary %s",async phase=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent,home}=setup(store);
  const id=meeting(store,start-1);
  const shot=store.addShot(id,testImage("png"),1);
  const other=store.addShot(id,testImage("jpeg"),2);
  const body=`[^pic]\n\n[^pic]: ![](dahlia://images/${shot})`+(phase==="another visible" ? ` ![](dahlia://images/${other})` : "");
  store.documents.save({id,kind:"summary",base:null,body});
  if (phase==="structured") store.summaryDocuments.correct(id,store.summaryDocuments.read(id).summary_version!,{
    schema_version:3,title:"",sections:[{id:crypto.randomUUID(),heading:"",blocks:[
      {id:crypto.randomUUID(),type:"image",screenshot_id:shot,content:{text:""}}]}]});
  let sent=false;
  const service=new Automation(store,{complete:async input=>{
    const hide=()=>store.documents.annotate({id,shot,hidden:true,caption:""});
    if (phase==="before send") hide();
    input.beforeSend?.();
    sent=true;
    if (phase!=="before send") hide();
    return quiet;
  }},()=>"idle",()=>{},()=>{});
  await service.tick(start);
  expect(sent).toBe(phase!=="before send");
  if (phase==="another visible") {
    expect(home.review().state).toEqual({checkpoint:start,waiting:[]});
  } else {
    expect(store.tasks.inbox(agent).tasks[0]?.status).toBe("failed");
    expect(home.review().version).toBeNull();
  }
});

test("a deleted screenshot leaves its meeting waiting for a regenerated summary",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {home}=setup(store);
  const id=meeting(store,start-1);
  const shot=store.addShot(id,testImage("jpeg"),1);
  const key={id,kind:"summary"} as const;
  store.documents.save({...key,base:null,body:`![][a]\n\n[a]: dahlia://images/${shot}`});
  store.documents.deleteShots({id,shots:[{id:shot,version:0}]});
  const first=runner(store);
  await first.service.tick(start);
  expect(home.review().state.waiting).toEqual([id]);
  store.documents.save({...key,base:store.documents.current(key),body:"Ready"});
  const next=runner(store);
  await next.service.tick(start+day);
  expect(next.inputs[0]?.meetings).toMatchObject([{id,summary:"Ready"}]);
  expect(home.review().state.waiting).toEqual([]);
});

test("weekday reviews page through new summaries, rotate at most five and preserve the queue on restart",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {agent,home} = setup(store);
  expect(nextRun({...schedule,agent},start+4*day)).toBe(start+7*day);
  meeting(store,start-7*day-1,"Expired");
  const pending = Array.from({length:7},(_,index)=>meeting(store,start-7*day+index));
  const trash = meeting(store,start-500,"Trash");
  store.library.organize({id:trash,trashed:true});
  const fresh = Array.from({length:31},(_,index)=>meeting(store,start-100+index,`Summary ${index}`));
  const first = runner(store);
  await first.service.tick(start);
  expect(first.inputs.map(input=>input.meetings.length)).toEqual([24,7]);
  expect(first.inputs.flatMap(input=>input.meetings.map(item=>item.id))).toEqual(fresh);
  expect(first.inputs[0]?.today).toBe("2026-12-21");
  expect(JSON.stringify(first.inputs)).not.toContain("Personal note");
  expect(home.review().state).toEqual({checkpoint:start,waiting:pending});
  expect(first.notices).toEqual([]);
  expect(store.tasks.inbox(agent).tasks).toEqual([]);
  const reopened = fixture.reopen();
  const next = meeting(reopened,start,"Newest");
  const deferred = meeting(reopened,start+1);
  reopened.documents.save({id:pending[1]!,kind:"summary",base:null,body:"Ready"});
  reopened.documents.save({id:pending[6]!,kind:"summary",base:null,body:"Next round"});
  reopened.library.organize({id:pending[2]!,trashed:true});
  const second = runner(reopened);
  await second.service.tick(start+day);
  expect(second.inputs[0]?.meetings.map(item=>item.id)).toEqual([next,pending[1]!]);
  expect(reopened.assistant.home(agent).review().state.waiting).toEqual([pending[5]!,pending[6]!,pending[0]!,pending[3]!,pending[4]!,deferred]);
  await second.service.tick(start+2*day);
  expect(second.inputs[1]?.meetings.map(item=>item.id)).toEqual([pending[6]!]);
});

test("recording meetings stay pending and a no-change review checks existing items even with no meetings",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {agent,home} = setup(store);
  const id = meeting(store,start-1,"Draft");
  const {recording} = store.beginRecording(id);
  const {service,inputs,notices} = runner(store, input=>JSON.stringify({changes:input.meetings.length ?
    [{before:"",after:"- [ ] 本人確認 · 月曜",meeting:id}] : [],report:input.meetings.length ? report : null}));
  await service.tick(start);
  expect(inputs).toHaveLength(0);
  expect(home.review().state.waiting).toEqual([id]);
  store.recordings.finish(recording,"finished");
  await service.tick(start+day);
  const file = home.review();
  expect(file.body).toBe("- [ ] 本人確認 · 月曜");
  expect(file.state.pending).toBeUndefined();
  expect(home.file(reviewPath)?.body).toBe(file.body);
  expect(store.tasks.inbox(agent).tasks[0]?.preview).toBe("## 確認待ち\n\n今日中に連絡");
  home.editReview("- [x] 自分で修正",file.version);
  expect(()=>home.editReview("stale",file.version)).toThrow();
  await service.tick(start+2*day);
  expect(inputs[1]).toMatchObject({list:"- [x] 自分で修正",meetings:[]});
  expect(store.tasks.counts().total).toBe(1);
  expect(notices).toEqual(["notice"]);
});

test("a saved report survives a failed inbox transaction and is delivered before any further model request",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {agent,home} = setup(store);
  meeting(store,start-1,"Reminder");
  const append = store.assistant.append.bind(store.assistant);
  store.assistant.append = (...args) => {
    if (args[2] === "assistant") throw new Error("insert failed");
    return append(...args);
  };
  await runner(store,()=>JSON.stringify({changes:[],report})).service.tick(start);
  const pending = home.review().state.pending;
  expect(pending).toMatchObject(report);
  expect(store.tasks.inbox(agent).tasks[0]?.status).toBe("failed");
  expect(store.assistant.conversations({id:agent,scope:"agent"}).threads).toEqual([]);
  const reopened = fixture.reopen();
  const retry = runner(reopened);
  const saved = reopened.assistant.home(agent);
  meeting(reopened,start+1,"New");
  await retry.service.tick(start+day);
  expect(retry.inputs).toHaveLength(0);
  expect(saved.review().state).toEqual({waiting:[],checkpoint:start});
  const sent = reopened.tasks.inbox(agent).tasks[0]!;
  expect(sent.preview).toContain(report.body);
  reopened.tasks.changeTask({id:sent.id,agent,action:"seen"});
  saved.saveReview({...saved.review(),state:{checkpoint:start,waiting:[],pending:{task:sent.id,...report}}});
  await retry.service.tick(start+2*day);
  expect(retry.inputs[0]?.meetings[0]?.summary).toBe("New");
  expect(retry.notices).toHaveLength(1);
  expect(saved.review().state.pending).toBeUndefined();
});

test("an edit, cancellation, paused schedule or malformed second page cannot overwrite the original",async()=>{
  for (const action of ["edit","cancel","pause","malformed"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const {agent,id,home} = setup(store);
    const original = home.editReview("# 手動",null);
    const first = meeting(store,start-10,"a".repeat(47000));
    meeting(store,start-1,"b".repeat(2000));
    const {service,inputs} = runner(store, input=>{
      if (action === "edit") home.editReview("# 更新",original.version);
      if (action === "cancel") service.requests().changeTask({agent,id:store.tasks.inbox(agent).tasks[0]!.id,action:"cancel"});
      if (action === "pause") store.tasks.changeSchedule({agent,id,action:"pause"});
      return input.meetings[0]?.id === first ? JSON.stringify({changes:[{before:"",after:"- [ ] item",meeting:first}],report}) : "not JSON";
    });
    await service.tick(start);
    expect(inputs).toHaveLength(action === "malformed" ? 2 : 1);
    expect(home.review().body).toBe(action === "edit" ? "# 更新" : "# 手動");
    expect(home.review().state).toEqual({waiting:[]});
    expect(store.tasks.inbox(agent).tasks[0]?.thread).toBeNull();
  }
});

test("each review page and the final commit recheck summary sources after yielding control",async()=>{
  for (const action of ["trash next","edit split","record final"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const {home,agent} = setup(store);
    const first = meeting(store,start-10,"a".repeat(action === "edit split" ? 49000 : 47000));
    const other = action === "trash next" ? meeting(store,start-1,"b".repeat(2000)) : undefined;
    const {service,inputs} = runner(store,()=>{
      if (other) store.library.organize({id:other,trashed:true});
      else if (action === "edit split") {
        const doc = {id:first,kind:"summary" as const};
        store.documents.save({...doc,base:store.documents.current(doc),body:"Revised"});
      } else store.beginRecording(first);
      return JSON.stringify({changes:[],report});
    });
    await service.tick(start);
    expect(inputs).toHaveLength(1);
    expect(home.review().version).toBeNull();
    expect(store.tasks.inbox(agent).tasks[0]?.status).toBe("failed");
  }
});

test("restrict updates to grounded checklist lines and reject unsafe files or corrupt state",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {home} = setup(store);
  const meetings = [{id:"one",title:"Meeting",summary:"Done",created:start}];
  const revise = (before:string,after:string,meeting="one")=>reviewChanges("# Keep\n- [ ] send\n- [x] done",meetings,
    JSON.stringify({changes:[{meeting,before,after}],report:null})).body;
  expect(revise("- [ ] send","- [x] send")).toContain("- [x] send");
  expect(revise("","- [ ] send")).toBe("# Keep\n- [ ] send\n- [x] done");
  expect(()=>revise("# Keep","- [ ] x")).toThrow();
  expect(()=>revise("- [x] done","- [ ] redo")).toThrow();
  expect(()=>revise("","- [ ] invented","other")).toThrow();
  expect(()=>revise("- [ ] send","")).toThrow();
  const file = join(home.path,reviewPath);
  const other = join(fixture.root,"separate.md");
  writeFileSync(other,"Private");
  symlinkSync(other,file);
  meeting(store,start-1,"Ready");
  const {service,inputs} = runner(store);
  await service.tick(start);
  expect(inputs).toHaveLength(0);
  expect(()=>home.editReview("change",null)).toThrow();
  expect(readFileSync(other,"utf8")).toBe("Private");
  expect(()=>home.saveReview({body:"<!-- dahlia-review:1 broken -->",state:{waiting:[]},version:null})).toThrow();
});
