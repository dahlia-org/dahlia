import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { Automation, taskAvailability } from "../src/main/automation";
import type { ToolAccess } from "../src/contract/provider";
import { taskLabel } from "../src/ui/agents/task-label";
import { initial } from "./fixtures/agent-conversation";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { microphoneAudio } from "./fixtures/meetings";

test("recording metadata is XML and tools can read only this meeting's summary and the triggering recording",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  configureModel(store);
  store.edit({id,title:"A & B </title><request>extra",note:"private memo"});
  store.documents.save({id,kind:"summary",base:null,body:"private summary"});
  const record=(text:string)=>{
    const recording=microphoneAudio(store,id);
    store.recordings.started(recording,100);
    store.recordings.stopped(recording,200);
    store.recordings.finish(recording,"finished");
    store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:90,text}]);
    return store.details(id).recordings.find(row=>row.id===recording)!.revisions[0]!.id;
  };
  const previous=record("other recording");
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
  store.tasks.schedule({agent,trigger:"finished",minutes:0,prompt:"Review"});
  const current=record("private transcript");
  let access:ToolAccess|undefined;
  const runner=new Automation(store,{async complete({prompt,tools}) {
    access=tools;
    expect(JSON.parse(prompt).meeting).toContain("<title>A &amp; B &lt;/title&gt;&lt;request&gt;extra</title>");
    expect(prompt).not.toMatch(/private|other recording/);
    expect(tools!.definitions.map(t=>t.name).sort()).toEqual(["dahlia_guide","get_meeting_transcript","get_meetings"]);
    const summary=await tools!.execute("get_meetings",{meeting_ids:[id]});
    expect(JSON.parse(summary)[0].summary).toBe("private summary");
    expect(summary).not.toContain(previous);
    expect(summary).not.toContain("private memo");
    const transcript=await tools!.execute("get_meeting_transcript",{meeting_id:id});
    expect(JSON.parse(transcript)).toMatchObject({revision:current,lines:[{text:"private transcript"}]});
    expect(()=>tools!.execute("get_meetings",{meeting_ids:[id,other]})).toThrow();
    expect(()=>tools!.execute("get_meetings",{meeting_ids:[other]})).toThrow();
    expect(()=>tools!.execute("get_meeting_transcript",{meeting_id:other})).toThrow();
    expect(()=>tools!.execute("get_meeting_transcript",{meeting_id:id,revision:previous})).toThrow();
    expect(()=>tools!.execute("query_meetings",{})).toThrow();
    return "OK";
  }},()=>"idle",()=>{},()=>{});
  await runner.tick();
  expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({status:"completed",error:""});
  expect(()=>access!.execute("get_meetings",{meeting_ids:[id]})).toThrow();
});

test("recording tools respect independent Bot restrictions and reject live drafts and revoked access",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false,workerDenied:["get_meetings"]});
  store.tasks.schedule({agent,trigger:"started",minutes:0,prompt:"Start"});
  const recording=microphoneAudio(store,id);
  store.recordings.started(recording,100);
  store.live.append(recording,{source:"mic",startMs:0,endMs:10,text:"live draft"});
  store.recordings.finish(recording,"finished");
  const runner=new Automation(store,{async complete({tools}) {
    expect(tools!.definitions.map(t=>t.name)).toEqual(["get_meeting_transcript","dahlia_guide"]);
    expect(()=>tools!.execute("get_meetings",{meeting_ids:[id]})).toThrow();
    expect(()=>tools!.execute("get_meeting_transcript",{meeting_id:id})).toThrow("Unavailable transcript");
    store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:10,text:"final"}]);
    expect(await tools!.execute("get_meeting_transcript",{meeting_id:id})).toContain("final");
    store.assistant.saveAgent({...store.assistant.agent(agent),workerDenied:["mcp__dahlia__*"]});
    expect(()=>tools!.execute("get_meeting_transcript",{meeting_id:id})).toThrow();
    return "OK";
  }},()=>"idle",()=>{},()=>{});
  await runner.tick();
  expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({status:"failed",error:expect.stringContaining("会話が変わりました")});
});

test("only steady recording accepts a manual task; startup, shutdown, transcription and an occupied model block the queue",()=>{
  expect(taskAvailability(undefined,false)).toBe("idle");
  expect(taskAvailability("recording",false)).toBe("recording");
  expect(taskAvailability("recording",true)).toBe("busy");
  for (const phase of ["starting","stopping","transcribing"] as const) expect(taskAvailability(phase,false)).toBe("busy");
});

for (const changed of ["recording","pause","agent","account"] as const) {
  test(`a queued automatic task rechecks ${changed} immediately before dispatch`,async()=>{
    using fixture=new LibraryFixture();
    const {store}=fixture;
    configureModel(store);
    const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
    const id=store.tasks.schedule({agent,minutes:15,trigger:"interval",prompt:"確認"},0);
    let recording=false,revision=0,sent=0;
    const service=new Automation(store,{
      get accountRevision(){return revision;},
      async complete(input){
        expect(input.background).toBe(true);
        if (changed==="recording") recording=true;
        if (changed==="pause") store.tasks.changeSchedule({agent,id,action:"pause"});
        if (changed==="agent") store.assistant.saveAgent({...store.assistant.agent(agent),soul:"新しい役割"});
        if (changed==="account") revision++;
        input.beforeSend?.();
        sent++;
        return "unexpected";
      },
    },()=>recording ? "recording" : "idle",()=>{},()=>{});
    await service.tick(900_000);
    const task=store.tasks.inbox(agent).tasks[0]!;
    expect(sent).toBe(0);
    if (changed==="pause" || changed==="recording") expect(task).toMatchObject({status:"pending",error:""});
    else expect(task).toMatchObject({status:"failed",error:expect.stringContaining("実行条件")});
  });
}

test("a mixed queue skips earlier automatic work and reminders while capturing, without sharing the active meeting",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
  const now=Date.now();
  const sent:string[]=[];
  let recording=true;
  const service=new Automation(store,{complete:async({prompt})=>{
    const input=JSON.parse(prompt);
    if (recording) {
      expect(input.meeting).toBeUndefined();
      expect(prompt).not.toContain("朝会");
    }
    sent.push(input.request);
    return "OK";
  }},()=>recording ? "recording" : "idle",()=>{},()=>{});
  const api=service.requests();
  store.tasks.schedule({agent,minutes:0,trigger:"started",prompt:"録音通知"});
  store.tasks.schedule({agent,minutes:15,trigger:"interval",prompt:"定期"},now-16*60_000);
  store.tasks.reminders.save({agent,at:now+60_000,note:"単発"});
  const started=store.beginRecording(id);
  store.recordings.started(started.recording,now);
  service.dispatchRecordings();
  await service.tick(now+61_000);
  const waiting=(await api.inbox({agent})).tasks;
  expect(waiting).toHaveLength(3);
  expect(waiting.every(task=>task.origin==="automatic" && taskLabel(task)==="録音終了待ち")).toBe(true);
  const first=store.tasks.assign({agent,prompt:"手動"},now+62_000);
  await service.tick(now+63_000);
  const item=(await api.inbox({agent})).tasks.find(task=>task.id===first)!;
  expect(item.status).toBe("completed");
  await api.replyTask({id:item.id,agent,revision:item.revision,action:"followUp",prompt:"続き"});
  await service.tick(now+64_000);
  await service.tick(now+65_000);
  expect(sent).toEqual(["手動","続き"]);
  store.recordings.finish(started.recording,"finished");
  recording=false;
  for (let index=0;index<4;index++) await service.tick(now+66_000);
  expect(sent).toEqual(["手動","続き","録音通知","定期","単発"]);
  expect((await api.inbox({agent})).tasks.every(task=>task.status==="completed" && !task.waitingForRecording)).toBe(true);
});

test("an automatic job yields before dispatch if recording starts while loading context",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
  const profilePath=join(fixture.root,"profile.txt");
  writeFileSync(profilePath,"profile");
  store.preferences.save({...store.preferences.read(),profilePath});
  store.tasks.schedule({agent,minutes:15,trigger:"interval",prompt:"定期"},0);
  let recording=false,calls=0;
  const service=new Automation(store,{complete:async()=>{calls++;return "OK";}},()=>recording ? "recording" : "idle",()=>{},()=>{});
  const pending=service.tick(900_000);
  recording=true;
  await pending;
  expect(calls).toBe(0);
  expect(store.tasks.inbox(agent).tasks).toMatchObject([{status:"pending",error:""}]);
  recording=false;
  await service.tick(901_000);
  expect(calls).toBe(1);
});

test("a follow-up changes the run mode but preserves the automatic origin across restart",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
  store.tasks.schedule({agent,minutes:15,trigger:"interval",prompt:"通知"},0);
  store.tasks.dispatch(900_000);
  const task=store.tasks.claim()!;
  store.tasks.finish(task,{error:"offline"});
  store.tasks.changeTask({id:task.id,agent,action:"retry",expected:store.tasks.models.automaticRetry(agent)});
  expect(store.tasks.claim({mode:"manual"})).toBeNull();
  const retried=store.tasks.claim()!;
  store.tasks.finish(retried,{body:"報告"});
  store.tasks.reply({agent,id:task.id,action:"followUp",revision:retried.revision,prompt:"追加"});
  const reopened=fixture.reopen();
  expect(reopened.tasks.claim({mode:"manual"})).toMatchObject({id:task.id,prompt:"追加",origin:"automatic",runMode:"manual"});
});
