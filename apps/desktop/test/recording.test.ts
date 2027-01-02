import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Media } from "../src/platform/media";
import type { Utterance } from "../src/contract/media";
import { databaseName, Store } from "../src/storage/store";
import { Database } from "bun:sqlite";
import { createMeeting, savedAudio, temporaryDirectories, waitFor } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

function recordingStatuses(root:string) {
  const db = new Database(join(root,databaseName),{readonly:true});
  try { return db.query("SELECT status FROM recordings ORDER BY rowid").all(); }
  finally { db.close(); }
}

test.each(["meeting", "recordings", "recordingStatus", "delivery"])("a failed %s observer cannot strand draft recording", async kind => {
  const root = temporaryDirectory();
  const store = new Store(root);
  try {
    store.preferences.save({...store.preferences.read(),source:"mic",autoTranscribe:false});
    const media = new Media("unused");
    let calls = 0, failures = 0;
    media.record = async (directory,_,events) => {
      calls++;
      writeFileSync(join(directory,"speech.ndjson"),'{"count":0}\n');
      await new Promise<void>(resolve => events.ready(resolve));
      writeFileSync(join(directory,"mic.caf"),"audio");
      writeFileSync(join(directory,"mic.start"),"0");
    };
    function notify(event:string) {
      if (kind === event) { failures++; throw new Error("observer unavailable"); }
    }
    const app = new Meetings(store,media,(_,event)=>notify(event),{
      errors:new MeetingErrors(()=>{}),recordingEventsReady:()=>notify("delivery"),
    });
    const id = app.newDraft().meeting!.id;
    app.record(id);
    expect(calls).toBe(1);
    expect(app.active?.phase).toBe("recording");
    app.stop(app.active!.recording);
    await waitFor(()=>app.active,undefined);
    expect(failures).toBeGreaterThan(0);
    expect(app.detail(id).recordings[0]?.audio).toBe(true);
  } finally { store.close(); }
  expect(recordingStatuses(root)).toEqual([{status:"finished"}]);
});

test.each(["preparation","capture"])("%s failure releases the job and permits retry on the materialized draft", async stage => {
  const root = temporaryDirectory();
  const store = new Store(root);
  try {
    const media = new Media("unused");
    media.record = () => { throw new Error("capture unavailable"); };
    const errors = new MeetingErrors(()=>{},()=>{ throw new Error("diagnostic unavailable"); });
    const clear = errors.clear.bind(errors);
    if (stage === "preparation") errors.clear = ()=>{ throw new Error("preparation unavailable"); };
    const app = new Meetings(store,media,()=>{},{errors});
    const id = app.newDraft().meeting!.id;
    app.record(id);
    await waitFor(()=>app.active,undefined);
    expect(app.detail(id).errors).toContainEqual(expect.objectContaining({message:`${stage} unavailable`}));
    errors.clear = clear;
    media.record = async (directory,settings,events) => new Promise<void>(resolve=>events.ready(resolve));
    app.record(id);
    expect(app.active?.phase).toBe("recording");
    await app.shutdown();
  } finally { store.close(); }
  expect(recordingStatuses(root)).toEqual([{status:"interrupted"},{status:"interrupted"}]);
});

test("recording snapshots the source, device and transcription policy; manual transcription remains available", async () => {
  const root = temporaryDirectory();
  const helper = join(root,"helper");
  writeFileSync(helper, `#!/bin/sh
set -e
if [ "$1" = record ]; then
  printf %s "$2" > ../options.json
  echo ready
  cat >/dev/null
  printf audio > mic.caf
  printf 0 > mic.start
else
  echo '{"lines":[{"source":"mic","startMs":0,"endMs":10,"text":"音声"}],"fallbackCount":0}'
fi`,{mode:0o700});
  const store = new Store(root);
  const app = new Meetings(store,new Media(helper),()=>{});
  const id = createMeeting(store,"録音");
  const original = store.preferences.read();
  store.preferences.save({...original,source:"mic",microphone:"USB microphone",live:false,autoTranscribe:false});
  app.record(id);
  store.preferences.save(original);
  await waitFor(()=>app.state().job?.phase,"recording");
  const recording = app.state().job!.recording;
  const options = await Bun.file(join(root,"options.json")).json();
  expect(options).toMatchObject({source:"mic",microphone:"USB microphone"});
  expect(options.subtitleSource).toBeUndefined();
  app.stop(recording);
  await waitFor(()=>app.state().job,undefined);
  expect(app.state(id).recordings[0]).toMatchObject({audio:true,revisions:[]});
  expect(app.state(id).recordings[0]?.missingTrack).toBeUndefined();
  app.transcribe(id,recording);
  await waitFor(()=>app.state().job,undefined);
  expect(app.state(id).recordings[0]?.revisions).toHaveLength(1);
  store.close();
});

test.each(["before", "drain"])("isolates a failed source %s and transcribes the remaining audio", async timing => {
  const root = temporaryDirectory(), helper = join(root,"helper");
  const warn = `echo '{"source":"mic","warning":"入力エラー"}'`;
  writeFileSync(helper, `#!/bin/sh
if [ "$1" = record ]; then
  ${timing === "before" ? warn : ""}
  echo ready
  cat >/dev/null
  printf audio > system.caf
  printf 0 > system.start
  ${timing === "drain" ? warn : ""}
else
  echo '{"lines":[{"source":"system","startMs":0,"endMs":10,"text":"音声"}],"fallbackCount":0}'
fi`,{mode:0o700});
  const store = new Store(root), id = createMeeting(store,"録音");
  const app = new Meetings(store,new Media(helper),()=>{});
  app.record(id);
  await waitFor(()=>app.active?.phase,"recording");
  if (timing === "before") expect(app.active?.source).toBe("system");
  app.stop(app.active!.recording);
  await waitFor(()=>app.active,undefined);
  const state = app.state(id);
  expect(state.errors[0]?.message).toContain("マイク：入力エラー");
  expect(state.recordings[0]).toMatchObject({audio:true,interrupted:true,missingTrack:"マイク"});
  expect(state.recordings[0]?.revisions).toHaveLength(1);
  store.close();
});

test("recordings are independent and screenshot denial cannot stop recording or transcription", async () => {
  const root = temporaryDirectory();
  const helper = join(root, "helper");
  writeFileSync(helper, `#!/bin/sh
set -e
if [ "$1" = record ]; then
  echo '{"count":0}' > speech.ndjson
  echo ready
  printf %s "$2" > ../options.json
  echo '{"source":"mic","lines":[{"text":"プレビュー","partial":true}],"revision":""}'
  cat >/dev/null
  printf audio > mic.caf
  printf 0 > mic.start
else
  test -f mic.caf
  echo '{"lines":[{"source":"mic","startMs":0,"endMs":10,"text":"こんにちは"},{"source":"system","startMs":20,"endMs":33,"text":"はい"}],"fallbackCount":0}'
fi
`, {mode:0o700});
  const store = new Store(root);
  store.preferences.save({...store.preferences.read(),live:true,subtitleSource:"both"});
  const media = new Media(helper);
  media.screenshot = async () => { throw new Error("denied"); };
  const events: string[] = [];
  const app = new Meetings(store, media, id => events.push(id));
  const id = createMeeting(store, " 朝会 ");
  const other = createMeeting(store, "別会議");
  expect(() => app.record("../other")).toThrow();
  for (let i = 0; i < 2; i++) {
    app.record(id);
    expect(() => app.record(id)).toThrow();
    await waitFor(() => app.state().job?.phase, "recording");
    const recording = app.state().job!.recording;
    await waitFor(()=>app.captions(recording).mic,"プレビュー");
    expect((await Bun.file(join(root,"options.json")).json()).subtitleSource).toBe("both");
    expect(app.captions("wrong")).toEqual({});
    await expect(app.capture(id)).rejects.toThrow("denied");
    expect(app.state(other).job?.phase).toBe("recording");
    expect(() => app.stop("wrong")).toThrow();
    app.stop(recording);
    expect(app.captions(recording)).toEqual({});
    await waitFor(() => app.state().job, undefined);
    const revision = app.state(id).recordings[i]!.revisions[0]!.id;
    expect(store.lines(id, revision).lines.map(line => [line.source,line.startMs,line.endMs,line.text])).toEqual([
      ["mic",0,10,"こんにちは"],["system",20,33,"はい"],
    ]);
  }
  expect(events.length).toBeGreaterThanOrEqual(6);
  const [first, second] = app.state(id).recordings;
  expect(first!.id).not.toBe(second!.id);
  expect(() => app.transcribe(other, first!.id)).toThrow();
  writeFileSync(helper, "#!/bin/sh\necho unavailable >&2\nexit 1\n");
  app.transcribe(id, first!.id);
  await waitFor(() => app.state(id).errors[0]?.message, "unavailable");
  store.close();
  const reopened = new Store(root);
  expect(reopened.details(id).meeting?.title).toBe("朝会");
  const [failed, unchanged] = reopened.details(id).recordings;
  expect(failed?.failure).toMatchObject({status:"failed", locale:"ja-JP"});
  expect(failed).toEqual({...first!, failure:failed?.failure});
  expect(unchanged).toEqual(second!);
  expect(await Bun.file(join(root, first!.id, "mic.caf")).text()).toBe("audio");
  reopened.close();
});

test("retry overrides recognition language and requires explicit consent to regenerate a summary",async()=>{
  const store = new Store(temporaryDirectory());
  const id = createMeeting(store,"会議");
  const recording = savedAudio(store, id);
  store.preferences.save({...store.preferences.read(),autoSummary:true,locale:"ja-JP"});
  const calls:string[]=[];
  const media = new Media("unused");
  media.transcribe=async (_cwd,_signal,locale)=>{
    calls.push(locale!);
    return [{source:"mic",text:"hello",startMs:1,endMs:2}];
  };
  const app = new Meetings(store, media, () => {}, {
    errors: new MeetingErrors(() => {}), transcribed: () => calls.push("summary"),
  });
  expect(()=>app.transcribe(id,recording,"invalid")).toThrow("認識言語");
  app.transcribe(id,recording,"en-US");
  await waitFor(()=>app.state().job,undefined);
  app.transcribe(id,recording,undefined,true);
  await waitFor(()=>app.state().job,undefined);
  expect(calls).toEqual(["en-US","ja-JP","summary"]);
  store.close();
});

test("cancel a stalled helper without replacing the previous transcript, then retry", async () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"会議");
  const recording = savedAudio(store, id);
  const helper = join(root,"helper");
  writeFileSync(helper,"#!/bin/sh\nexec sleep 20\n",{mode:0o700});
  const app = new Meetings(store,new Media(helper),()=>{});
  store.recordings.saveTranscript(recording,[{source:"mic",text:"保存済み",startMs:1,endMs:2}]);
  app.transcribe(id,recording);
  expect(() => app.cancel("other")).toThrow();
  app.cancel(recording);
  await waitFor(() => app.state().job,undefined);
  expect(app.state(id).recordings[0]?.failure?.status).toBe("cancelled");
  expect(app.state().recordings[0]?.revisions).toHaveLength(1);
  writeFileSync(helper,`#!/bin/sh\necho '{"lines":[{"source":"mic","text":"再試行","startMs":0,"endMs":5}],"fallbackCount":0}'\n`);
  app.transcribe(id,recording);
  await waitFor(() => app.state().job,undefined);
  expect(app.state().recordings[0]?.revisions).toHaveLength(2);
  store.close();
});

test("a cancelled late result cannot create a transcript revision", async () => {
  const store = new Store(temporaryDirectory());
  const id = createMeeting(store,"会議");
  const rec = savedAudio(store, id);
  const late = Promise.withResolvers<Utterance[]>();
  const media = new Media("unused");
  media.transcribe = () => late.promise;
  const app = new Meetings(store,media,()=>{});
  app.transcribe(id,rec);
  app.cancel(rec);
  late.resolve([{source:"mic",text:"late",startMs:0,endMs:1}]);
  await waitFor(() => app.state().job,undefined);
  expect(app.state().recordings[0]?.revisions).toEqual([]);
  store.close();
});

for (const phase of ["starting","recording","stopping"]) {
  test("quit waits for the helper and indexes delayed audio during " + phase, async () => {
    const root = temporaryDirectory();
    const store = new Store(root);
    const id = createMeeting(store,"会議");
    const media = new Media("unused");
    const start = Promise.withResolvers<void>();
    const drain = Promise.withResolvers<void>();
    let stops = 0, transcriptions = 0;
    media.record = async (dir, _settings, {ready}) => {
      await start.promise;
      ready(() => { stops++; });
      await drain.promise;
      writeFileSync(join(dir,"mic.start"),"0");
      writeFileSync(join(dir,"mic.caf"),"late audio");
    };
    media.transcribe = async () => { transcriptions++; return []; };
    const app = new Meetings(store,media,()=>{});
    app.record(id);
    if (phase !== "starting") {
      start.resolve();
      await waitFor(()=>app.state().job?.phase,"recording");
    }
    if (phase === "stopping") app.stop(app.state().job!.recording);
    const done = app.shutdown();
    expect(app.shutdown()).toBe(done);
    start.resolve();
    await waitFor(()=>stops,1);
    expect(done).toBeDefined();
    expect(app.state().job).toBeDefined();
    drain.resolve();
    await done;
    expect(app.shutdown()).toBeUndefined();
    expect(transcriptions).toBe(0);
    store.close();
    const reopened = new Store(root);
    expect(reopened.details(id).recordings[0]?.audio).toBeTrue();
    reopened.close();
  });
}
