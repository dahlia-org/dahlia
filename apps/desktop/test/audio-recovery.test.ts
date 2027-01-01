import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { existsSync, rmSync, writeFileSync, renameSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { databaseName, Store } from "../src/storage/store";
import { createMeeting, savedAudio, temporaryDirectories } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

test("expiry requires completed intact audio and retains the transcript",()=>{
  const root = temporaryDirectory(), store = new Store(root), id = createMeeting(store,"録音");
  const add = (status:"finished"|"interrupted"="finished",transcribed=true)=>{
    const {recording} = store.beginRecording(id,undefined,"mic");
    writeFileSync(join(root,recording,"mic.start"),"1");
    writeFileSync(join(root,recording,"mic.caf"),"audio");
    writeFileSync(join(root,recording,"speech.languages"),"[]");
    store.recordings.finish(recording,status);
    if (transcribed) {
      const input = store.recordings.beginTranscription(id,recording,store.preferences.recording());
      store.recordings.saveTranscript(input,[{source:"mic",startMs:0,endMs:15,text:"発言"}]);
    }
    return recording;
  };
  const finished=add(), interrupted=add("interrupted"), untouched=add("finished",false), swapped=add(), failed=add(), redirected=add();
  store.recordings.retention.retry(failed);
  const file = (recording:string)=>join(root,recording,"mic.caf");
  renameSync(file(swapped),join(root,"original"));
  writeFileSync(file(swapped),"other");
  renameSync(join(root,redirected),join(root,"moved"));
  symlinkSync(join(root,"moved"),join(root,redirected));
  const now = Date.now();
  store.recordings.retention.expire(0,now+10*86400000);
  store.recordings.retention.expire(3,now+2*86400000);
  expect(existsSync(file(finished))).toBe(true);
  store.recordings.retention.expire(3,now+3*86400000);
  expect(existsSync(file(finished))).toBe(false);
  expect(existsSync(join(root,finished,"speech.languages"))).toBe(false);
  for (const recording of [swapped,interrupted,untouched,failed,redirected]) expect(existsSync(file(recording))).toBe(true);
  expect(store.details(id).recordings.find(item=>item.id===finished)?.audio).toBe(false);
  const meetings = new Meetings(store, new Media("unused"), () => {});
  expect(() => meetings.transcribe(id, finished)).toThrow("保存された音声がありません");
  expect(meetings.active).toBeUndefined();
  expect(store.documents.transcript(id).find(line=>line.recording===finished)?.text).toBe("発言");
  store.close();
});

test("a full page of changed recordings does not starve later expiry or prevent a later retry", () => {
  const root = temporaryDirectory(), store = new Store(root), meeting = createMeeting(store, "保持");
  const file = (recording:string) => join(root,recording,"mic.caf");
  const recordings = Array.from({length:21}, () => {
    const recording = savedAudio(store,meeting);
    const input = store.recordings.beginTranscription(meeting,recording,store.preferences.recording());
    store.recordings.saveTranscript(input,[{source:"mic",startMs:0,endMs:15,text:"発言"}]);
    return recording;
  });
  const changed = recordings.slice(0,20), last = recordings[20]!;
  for (const recording of changed) {
    renameSync(file(recording),join(root,recording+".original"));
    writeFileSync(file(recording),"other");
  }
  const expired = Date.now()+2*86400000;
  store.recordings.retention.expire(1,expired);
  expect(existsSync(file(last))).toBe(true);
  store.recordings.retention.expire(1,expired);
  expect(existsSync(file(last))).toBe(false);
  for (const recording of changed) expect(existsSync(file(recording))).toBe(true);
  const restored = changed[0]!;
  renameSync(join(root,restored+".original"),file(restored));
  store.recordings.retention.expire(1,expired);
  expect(existsSync(file(restored))).toBe(false);
  store.close();
});

test("a journal or unrelated file never becomes eligible for expiry, even if removed before commit", () => {
  const root = temporaryDirectory(), store = new Store(root), meeting = createMeeting(store,"復旧");
  const speech = [{source:"mic",startMs:0,endMs:10,text:"保存"}] as const;
  for (const name of ["speech.ndjson","extra.txt"]) {
    const recording = savedAudio(store,meeting);
    const extra = join(root,recording,name);
    writeFileSync(extra,"unknown");
    const input = store.recordings.beginTranscription(meeting,recording,store.preferences.recording());
    if (name==="extra.txt") renameSync(extra,join(root,name));
    store.recordings.saveTranscript(input,[...speech]);
    store.recordings.retention.expire(1,Date.now()+2*86400000);
    expect(existsSync(join(root,recording,"mic.caf"))).toBe(true);
    expect(existsSync(name==="extra.txt" ? join(root,name) : extra)).toBe(true);
  }
  const unverified = savedAudio(store,meeting);
  store.recordings.saveTranscript(unverified,[...speech]);
  store.recordings.retention.expire(1,Date.now()+2*86400000);
  expect(existsSync(join(root,unverified,"mic.caf"))).toBe(true);
  expect(store.documents.transcript(meeting)).toHaveLength(3);
  store.close();
});

test("a partially completed purge resumes after restart with unlimited retention, but never starts a new one", () => {
  const root = temporaryDirectory(), store = new Store(root), meeting = createMeeting(store,"再起動");
  const pending = savedAudio(store,meeting), retained = savedAudio(store,meeting);
  for (const recording of [pending,retained]) {
    const input = store.recordings.beginTranscription(meeting,recording,store.preferences.recording());
    store.recordings.saveTranscript(input,[{source:"mic",startMs:0,endMs:15,text:"記録"}]);
  }
  store.close();
  const db = new Database(join(root,databaseName));
  expect(db.run("UPDATE audio_retention SET pending=1 WHERE recording=?",[pending]).changes).toBe(1);
  db.close();
  rmSync(join(root,pending,"mic.start"));
  const reopened = new Store(root);
  reopened.recordings.retention.expire(0,Date.now()+10*86400000);
  expect(existsSync(join(root,pending,"mic.caf"))).toBe(false);
  expect(existsSync(join(root,retained,"mic.caf"))).toBe(true);
  expect(reopened.details(meeting).recordings.find(item=>item.id===pending)?.audio).toBe(false);
  expect(reopened.documents.transcript(meeting)).toHaveLength(2);
  reopened.close();
});

test("missing audio cannot silently replace a complete transcript", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const meeting = createMeeting(store, "A");
  const {recording, directory:dir} = store.beginRecording(meeting);
  writeFileSync(join(dir,"mic.caf"),"first");
  writeFileSync(join(dir,"mic-1.caf"),"second");
  writeFileSync(join(dir,"mic.start"),"0");
  writeFileSync(join(dir,"mic-1.start"),"300");
  store.recordings.finish(recording,"finished");
  store.recordings.saveTranscript(recording,[{text:"complete",source:"mic",startMs:0,endMs:100}]);
  rmSync(join(dir,"mic-1.caf"));
  expect(() => store.recordings.audioDirectory(meeting,recording)).toThrow("一部");
  const revision = store.details(meeting).recordings[0]!.revisions[0]!;
  expect(store.lines(meeting,revision.id).lines[0]?.text).toBe("complete");
  store.close();
});

test("missing first or middle segments on recovery block incomplete revisions", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"中断");
  for (const names of [["mic","mic-2","system"],["mic","system-1"]]) {
    const {recording:rec} = store.beginRecording(id);
    store.recordings.saveTranscript(rec,[{source:"mic",startMs:0,endMs:10,text:"以前の版"}]);
    for (const name of names) {
      writeFileSync(join(root,rec,name+".caf"),"audio");
      writeFileSync(join(root,rec,name+".start"),"1");
    }
  }
  store.close();
  const recovered = new Store(root);
  const records = recovered.details(id).recordings;
  expect(records).toHaveLength(2);
  for (const rec of records) {
    expect(rec.audioProblem).toContain("一部");
    expect(() => recovered.recordings.audioDirectory(id,rec.id)).toThrow("一部");
    expect(() => recovered.recordings.saveTranscript(rec.id,[])).toThrow("一部");
    expect(recovered.lines(id,rec.revisions[0]!.id).lines[0]?.text).toBe("以前の版");
  }
  recovered.close();
});

test("the index and both files are evidence of expected trailing audio", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"区間");
  const {recording:early} = store.beginRecording(id), {recording:late} = store.beginRecording(id);
  for (const rec of [early,late]) {
    writeFileSync(join(root,rec,"mic.caf"),"audio");
    writeFileSync(join(root,rec,"mic.start"),"0");
  }
  store.recordings.finish(late,"finished");
  for (const rec of [early,late]) writeFileSync(join(root,rec,"mic-1.start"),"300");
  store.close();
  const reopened = new Store(root);
  for (const rec of [early,late]) {
    expect(() => reopened.recordings.audioDirectory(id,rec)).toThrow("一部");
    expect(() => reopened.recordings.saveTranscript(rec,[])).toThrow("一部");
  }
  rmSync(join(root,early,"mic-1.start"));
  expect(() => reopened.recordings.audioDirectory(id,early)).toThrow("一部");
  reopened.close();
});
