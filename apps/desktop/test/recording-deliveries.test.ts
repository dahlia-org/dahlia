import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { Automation } from "../src/main/automation";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { databaseName, Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { microphoneAudio, waitFor } from "./fixtures/meetings";

const active={...initial,...automaticModel,paused:false,dreaming:false};
const started={trigger:"started",minutes:0,prompt:"Start"} as const;
const finished={trigger:"finished",minutes:0,prompt:"Finish"} as const;
const line={source:"mic",startMs:0,endMs:100,text:"Recovered"} as const;

function restart(fixture:LibraryFixture,sql:string) {
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  try { db.exec(sql); } finally { db.close(); }
  return fixture.store=new Store(fixture.root);
}

test("failed task insertion replays once after restart, only for subscriptions and destinations active at capture",async()=>{
  using fixture=new LibraryFixture();
  const {id}=fixture;
  let store=restart(fixture,`CREATE TRIGGER fail_delivery BEFORE INSERT ON task_recordings
    BEGIN SELECT raise(ABORT,'busy'); END`);
  configureModel(store);
  const agent=store.assistant.saveAgent(active);
  store.preferences.save({...store.preferences.read(),intakeProvider:"other",intakeModel:"reader"});
  const inactive=store.assistant.saveAgent({...active,name:"Later",paused:true});
  store.tasks.schedule({...started,agent});
  store.tasks.schedule({...finished,agent});
  store.tasks.schedule({...finished,agent:inactive});
  const off=store.tasks.schedule({...finished,agent,prompt:"Off"});
  store.tasks.changeSchedule({id:off,agent,action:"pause"});
  const recording=microphoneAudio(store,id);
  const received=Date.now()-1000;
  expect(store.recordings.started(recording,received)).toBeTrue();
  store.tasks.schedule({...started,agent,prompt:"Too late"});
  store.recordings.started(recording,Date.now());
  expect(store.recordings.finish(recording,"finished")).toMatchObject({status:"finished",eventsSaved:true});
  store.recordings.saveTranscript(recording,[line]);
  const sent:string[]=[];
  const service=()=>new Automation(store,{async complete(input){
    input.beforeSend!();
    expect(input.model).toBe("mock");
    sent.push(JSON.parse(input.prompt).request);
    return "Report";
  }},()=>"idle",()=>{},()=>{});
  service().dispatchRecordings();
  expect(store.tasks.inbox(agent)).toMatchObject({tasks:[],pendingRecordings:2});
  expect(store.tasks.events({agent}).events).toBeEmpty();
  expect(store.details(id).recordings[0]).toMatchObject({interrupted:false,audio:true});
  store.tasks.changeSchedule({id:off,agent,action:"resume"});
  store.tasks.schedule({...finished,agent,prompt:"After stop"});
  store.assistant.saveAgent({...store.assistant.agent(inactive),paused:false});
  store.preferences.save({...store.preferences.read(),model:"different"});
  store=restart(fixture,"DROP TRIGGER fail_delivery");
  const runner=service();
  await runner.tick();
  runner.dispatchRecordings();
  await runner.tick();
  store=fixture.reopen();
  await service().tick();
  expect(sent).toEqual(["Start","Finish"]);
  expect(store.tasks.inbox(agent).pendingRecordings).toBe(0);
  expect(store.tasks.inbox(inactive).tasks).toBeEmpty();
  expect(store.tasks.events({agent}).events).toMatchObject([{kind:"finished"},{kind:"started",received}]);
});

test("a batch of stalled recordings does not block later deliveries",()=>{
  using fixture=new LibraryFixture();
  const store=restart(fixture,`CREATE TRIGGER fail_delivery BEFORE INSERT ON tasks WHEN NEW.prompt='Blocked'
    BEGIN SELECT raise(ABORT,'busy'); END`);
  const agent=store.assistant.saveAgent(active);
  store.tasks.schedule({...started,agent,prompt:"Blocked"});
  for (let index=0;index<50;index++) {
    const recording=microphoneAudio(store,fixture.id);
    store.recordings.started(recording,Date.now());
    store.recordings.finish(recording,"finished");
  }
  store.tasks.schedule({...started,agent,prompt:"Available"});
  store.recordings.started(microphoneAudio(store,fixture.other),Date.now());
  expect(store.tasks.recordings.drain()).toBe(0);
  expect(store.tasks.recordings.drain()).toBe(1);
  expect(store.tasks.inbox(agent)).toMatchObject({tasks:[{prompt:"Available"}],pendingRecordings:51});
});

test("edits, deletion and trash revoke undelivered work while a rename and pause retain the original request",()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const agent=store.assistant.saveAgent(active);
  const schedule=(prompt:string)=>store.tasks.schedule({...started,agent,prompt});
  const keep=schedule("Keep"),edit=schedule("Before"),remove=schedule("Remove");
  for (const meeting of [id,other]) store.recordings.started(microphoneAudio(store,meeting),Date.now());
  expect(store.tasks.inbox().pendingRecordings).toBe(6);
  store.tasks.schedule({...started,agent,id:edit,prompt:"After"});
  store.tasks.schedule({...started,agent,id:edit,prompt:"Before"});
  store.tasks.changeSchedule({id:remove,agent,action:"delete"});
  store.tasks.schedule({...started,agent,id:keep,prompt:"Keep",name:"Renamed"});
  store.tasks.changeSchedule({id:keep,agent,action:"pause"});
  store.library.organize({id:other,trashed:true});
  store.library.organize({id:other,trashed:false});
  expect(store.tasks.recordings.drain()).toBe(1);
  expect(store.tasks.claim()).toBeNull();
  store.tasks.changeSchedule({id:keep,agent,action:"resume"});
  expect(store.tasks.claim()).toMatchObject({prompt:"Keep",meeting:id});
});

for (const failure of ["track","missing","journal","snapshot","unavailable","none"] as const) {
  test(`recording, transcription and agent delivery agree after ${failure}`,async()=>{
    using fixture=new LibraryFixture();
    const {id}=fixture;
    const store=failure==="snapshot" ? restart(fixture,`CREATE TRIGGER fail_snapshot BEFORE INSERT ON recording_deliveries
      BEGIN SELECT raise(ABORT,'busy'); END`) : fixture.store;
    const agent=store.assistant.saveAgent(active);
    store.tasks.schedule({...finished,agent});
    store.preferences.save({...store.preferences.read(),autoTranscribe:true});
    const media=new Media("unused");
    media.record=async(directory,_settings,{ready,trackFailed,speechWarning})=>{
      ready(()=>{});
      for (const source of failure==="missing" ? ["mic"] : ["mic","system"]) {
        writeFileSync(join(directory,`${source}.caf`),"audio");
        writeFileSync(join(directory,`${source}.start`),"0");
      }
      if (failure!=="journal") writeFileSync(join(directory,"speech.ndjson"),'{"count":0}\n');
      if (failure==="unavailable") speechWarning("Language unavailable");
      if (failure==="track") trackFailed("system","Interrupted");
    };
    media.transcribe=async()=>[line];
    const errors=new MeetingErrors(()=>{});
    const app=new Meetings(store,media,()=>{},{errors,recordingEventsReady:()=>store.tasks.recordings.drain()});
    app.record(id);
    await waitFor(()=>app.active,undefined);
    expect(store.details(id).recordings[0]?.interrupted).toBe(["track","missing","journal"].includes(failure));
    expect(store.documents.transcript(id).map(item=>item.text)).toEqual(["Recovered"]);
    expect(!!errors.get(id,"recordingEvents")).toBe(failure==="snapshot");
    expect(!!errors.get(id,"liveTranscript")).toBe(failure==="journal" || failure==="unavailable");
    expect(store.tasks.events({agent}).events.map(event=>event.kind)).toEqual(failure==="none" || failure==="unavailable" ? ["finished"] : []);
    expect(fixture.reopen().tasks.recordings.drain()).toBe(0);
  });
}
