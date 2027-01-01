import { afterEach, beforeEach, expect, test } from "bun:test";
import { mkdtempSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Media } from "../src/platform/media";
import { Database } from "bun:sqlite";
import { databaseName, Store } from "../src/storage/store";

let root: string;
let store: Store;
const id = crypto.randomUUID();
const line = {source:"mic", startMs:0, endMs:20, text:"保存済み"} as const;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "dahlia-transcription-"));
  store = new Store(root);
  store.materialize({id, title:"会議", created:Date.now(), note:""});
});
afterEach(() => {
  store.close();
  rmSync(root, {recursive:true, force:true});
});

function finish(live = false) {
  const {recording, directory} = store.beginRecording(id, undefined, "mic");
  writeFileSync(join(directory, "mic.start"), "0");
  writeFileSync(join(directory, "mic.caf"), "original");
  if (live) store.live.append(recording, line);
  store.recordings.finish(recording, "finished");
  return recording;
}

test("restoring transcript history keeps an interruption without claiming audio is available", async () => {
  const {recording} = store.beginRecording(id);
  store.recordings.finish(recording, "interrupted");
  store.recordings.saveTranscript(recording, [line]);
  await store.backups.restore(await store.backups.create());
  const restored = store.library.search({}).items.find(item => item.id !== id)!;
  expect(store.details(restored.id).recordings[0]).toMatchObject({interrupted:true, audio:false});
});

function reopen() {
  store.close();
  store = new Store(root);
  return store.recordings.transcriptions;
}

test("live and batch default to Japanese and remember independent choices",()=>{
  expect(store.preferences.recording()).toMatchObject({subtitleLocale:"ja-JP",locale:"ja-JP",languageDetection:"off"});
  const prefs=store.preferences.read();
  store.preferences.save({...prefs,locale:"en-US"});
  reopen();
  expect(store.preferences.recording()).toMatchObject({subtitleLocale:"ja-JP",locale:"en-US",languageDetection:"off"});
  store.preferences.save({...prefs,subtitleLocale:"auto"});
  reopen();
  expect(store.preferences.recording()).toMatchObject({subtitleLocale:"auto",languageDetection:"off"});
  store.preferences.save({...prefs,recognition:{...prefs.recognition,automatic:true}});
  reopen();
  expect(store.preferences.recording()).toMatchObject({subtitleLocale:"ja-JP",languageDetection:["ja-JP","en-US"]});
});

test("interrupted attempts preserve their fixed language without enabling downloads", () => {
  const recording = finish();
  store.recordings.beginTranscription(id, recording, {...store.preferences.recording(), locale:"fr-FR",languageDetection:"off"});
  expect(reopen().failure(recording)).toMatchObject({status:"interrupted", locale:"fr-FR", languageDetection:"off"});
});

test("the helper receives empty options for all installed languages and no options for fixed recognition",async()=>{
  const helper=join(root,"helper");
  writeFileSync(helper,`#!/bin/sh
printf '%s %s' "$#" "$4" > args
echo '{"lines":[{"source":"mic","text":"hello","startMs":0,"endMs":5}],"fallbackCount":0}'`,{mode:0o700});
  const media=new Media(helper);
  for (const detection of ["all","off"] as const) {
    await media.transcribe(root,new AbortController().signal,"en-US",1,detection);
    expect(await Bun.file(join(root,"args")).text()).toBe(detection==="all" ? "4 {}" : "3 ");
  }
});

test("manual detection uses selected languages without changing new recordings",async()=>{
  const recording=finish();
  const current=store.preferences.read();
  const selected=["en-US","ja-JP"];
  store.preferences.save({...current,recognition:{automatic:false,scope:"selected",selected}});
  const helper=join(root,"helper");
  writeFileSync(helper,`#!/bin/sh
printf %s "$4" > ../detection.json
echo '{"lines":[{"source":"mic","text":"hello","startMs":0,"endMs":5}],"fallbackCount":0}'`,{mode:0o700});
  const done=Promise.withResolvers<void>();
  const app=new Meetings(store,new Media(helper),()=>{if (!app.active) done.resolve();});
  expect(()=>app.transcribe(id,recording,"fr-FR")).toThrow("認識言語");
  app.transcribe(id,recording,"auto");
  await done.promise;
  expect(await Bun.file(join(root,"detection.json")).json()).toEqual({candidates:selected});
  expect(store.documents.transcript(id)[0]?.text).toBe("hello");
  expect(store.preferences.recording().languageDetection).toBe("off");
});

test.each([false,true])("automatic retries restore candidates and timeout without summary (legacy format %s)", async legacy => {
  const recording = finish();
  const settings = store.preferences.read();
  for (const selected of [[], ["xx"], ["ja-JP", "ja-JP"]]) {
    expect(() => store.preferences.save({...settings, recognition:{...settings.recognition,selected}})).toThrow("自動判定");
  }
  store.preferences.save({...settings, recognition:{automatic:true,scope:"selected",selected:["en-US", "ja-JP"]}, stallMinutes:3});
  store.recordings.beginTranscription(id, recording, store.preferences.recording());
  store.preferences.save({...settings, autoSummary:true});
  store.close();
  if (legacy) {
    using db = new Database(join(root,databaseName));
    db.run("UPDATE transcription_attempts SET language_detection=? WHERE recording=?",
      [JSON.stringify({redetect:true,candidates:["en-US","ja-JP"]}),recording]);
  }
  store = new Store(root);
  const failure = store.recordings.transcriptions.notice()!.failure!;
  expect(failure.languageDetection).toEqual(["en-US", "ja-JP"]);
  const helper = join(root, "helper");
  writeFileSync(helper, `#!/bin/sh
test "$2:$3" = 'ja-JP:3' || exit 1
printf %s "$4" > ../detection.json
echo '{"lines":[{"source":"mic","text":"hello","startMs":0,"endMs":5}],"fallbackCount":1}'`, {mode:0o700});
  const done = Promise.withResolvers<void>();
  const errors = new MeetingErrors(() => {});
  let summaries = 0;
  const app = new Meetings(store, new Media(helper), () => { if (!app.active) done.resolve(); },
    {errors, transcribed: () => summaries++});
  expect(() => app.transcribe(id, recording, undefined, false, "stale")).toThrow("状態");
  app.transcribe(id, recording, undefined, false, failure.attempt);
  await done.promise;
  expect(await Bun.file(join(root,"detection.json")).json()).toEqual({
    candidates:["en-US", "ja-JP"],
  });
  expect(store.documents.transcript(id)[0]?.text).toBe("hello");
  expect(errors.get(id,"transcription")?.message).toContain("1 区間の言語を判定できませんでした");
  expect(summaries).toBe(0);
});

test("a same-length audio replacement during recognition keeps the old version and both audio files", async () => {
  const recording = finish();
  store.recordings.saveTranscript(recording, [line]);
  const original = join(root, "original.caf");
  const audio = join(root, recording, "mic.caf");
  const media = new Media("unused");
  const errors = new MeetingErrors(() => {});
  async function transcribe() {
    const done = Promise.withResolvers<void>();
    const app = new Meetings(store, media, () => { if (!app.active) done.resolve(); }, {errors});
    app.transcribe(id, recording);
    await done.promise;
  }
  media.transcribe = async () => {
    renameSync(audio, original);
    writeFileSync(audio, "replaced");
    return [{...line, text:"不確かな結果"}];
  };
  await transcribe();
  const attempts = reopen();
  store.recordings.retention.expire(1, Date.now() + 2 * 86400000);
  expect(await Bun.file(audio).exists()).toBe(true);
  expect(await Bun.file(audio).text()).toBe("replaced");
  expect(await Bun.file(original).text()).toBe("original");
  expect(attempts.notice()).toMatchObject({recording, failure:{status:"failed"}});
  expect(errors.get(id, "transcription")?.message).toContain("録音ファイル");
  expect(store.documents.transcript(id)[0]?.text).toBe(line.text);
  expect(store.details(id).recordings[0]?.revisions).toHaveLength(1);
  renameSync(audio, join(root, "replacement.caf"));
  renameSync(original, audio);
  media.transcribe = async () => [{...line, text:"再試行"}];
  await transcribe();
  expect(attempts.notice()).toBeUndefined();
  expect(store.documents.transcript(id)[0]?.text).toBe("再試行");
  store.recordings.retention.expire(1, Date.now() + 2 * 86400000);
  expect(await Bun.file(audio).exists()).toBe(false);
});

test("stalled retries keep audio and the previous version until success; dismiss only affects this attempt", async () => {
  const recording = finish();
  store.recordings.saveTranscript(recording, [line]);
  const helper = join(root, "helper");
  writeFileSync(helper, `#!/bin/sh\ntest "$2:$3" = 'en-US:2' || exit 1\nexit 2\n`, {mode:0o700});
  store.preferences.save({...store.preferences.read(), stallMinutes:2, autoSummary:true});
  let summaries = 0;
  async function retry() {
    const done = Promise.withResolvers<void>();
    const app = new Meetings(store, new Media(helper), () => {
      if (!app.active) done.resolve();
    }, {errors: new MeetingErrors(() => {}), transcribed: () => summaries++});
    app.transcribe(id, recording, "en-US");
    expect(store.recordings.transcriptions.pending(0).items).toHaveLength(0);
    await done.promise;
    return app.state(id).transcriptionNotice;
  }
  const first = await retry();
  expect(first).toMatchObject({id, recording, failure:{status:"stalled", locale:"en-US", stallMinutes:2}});
  const attempt = first!.failure!.attempt;
  const attempts = reopen();
  expect(attempts.notice()).toEqual(first);
  store.recordings.retention.expire(1, Date.now() + 10 * 86400000);
  expect(await Bun.file(join(root, recording, "mic.caf")).text()).toBe("original");
  expect(store.documents.transcript(id)[0]?.text).toBe(line.text);
  store.library.organize({id, trashed:true});
  expect(attempts.notice()).toBeUndefined();
  expect(attempts.pending(0).items).toHaveLength(0);
  store.library.organize({id, trashed:false});
  attempts.dismiss(attempt);
  const resumed = reopen();
  expect(resumed.notice()).toBeUndefined();
  expect(resumed.pending(0).items).toEqual([first!]);
  const second = await retry();
  expect(second?.failure?.attempt).not.toBe(attempt);
  expect(() => resumed.dismiss(attempt)).toThrow("状態が変わりました");
  expect(resumed.notice()).toEqual(second);
  writeFileSync(helper, `#!/bin/sh\necho '{"lines":[{"source":"mic","text":"再試行","startMs":0,"endMs":5}],"fallbackCount":0}'\n`);
  expect(await retry()).toBeUndefined();
  expect(resumed.pending(0).items).toHaveLength(0);
  expect(store.details(id).recordings[0]?.revisions).toHaveLength(2);
  expect(store.documents.transcript(id)[0]?.text).toBe("再試行");
  expect(summaries).toBe(0);
});

test("restart recovers running attempts without starting recognition, and pages live-only or untouched audio", () => {
  const untouched = Array.from({length:10}, () => finish());
  const live = finish(true);
  const running = finish();
  store.recordings.beginTranscription(id, running, store.preferences.recording());
  const attempts = reopen();
  expect(attempts.notice()).toMatchObject({recording:running, failure:{status:"interrupted"}});
  const first = attempts.pending(0);
  const last = attempts.pending(10);
  expect(first.items).toHaveLength(10);
  expect(first.more).toBe(true);
  expect(last.more).toBe(false);
  expect([...first.items, ...last.items].map(item=>item.recording)).toEqual([running, live, ...untouched.reverse()]);
  expect(() => attempts.pending(-1)).toThrow();
  expect(() => attempts.pending(0.5)).toThrow();
  for (const stallMinutes of [0, 4]) {
    expect(() => store.preferences.save({...store.preferences.read(), stallMinutes})).toThrow("待機時間");
  }
  expect(store.preferences.read().stallMinutes).toBe(1);
});
