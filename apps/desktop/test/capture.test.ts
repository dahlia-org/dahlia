import { expect, test } from "bun:test";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import { MeetingErrors } from "../src/main/meeting-errors";
import { defaultScreenshots } from "../src/contract/recording-preferences";
import { captionProcessSnapshot, floatingCaptions } from "../src/platform/floating-captions";
import { Media } from "../src/platform/media";
import type { Utterance } from "../src/contract/media";
import { Store } from "../src/storage/store";
import { createMeeting, savedAudio, temporaryDirectories, waitFor } from "./fixtures/meetings";
import { LibraryFixture } from "./fixtures/library";

const temporaryDirectory = temporaryDirectories();

test("automatic capture publishes only the crop, ignores late frames and cannot interrupt audio",async()=>{
  const store = new Store(temporaryDirectory()), id = createMeeting(store,"録音");
  store.preferences.save({...store.preferences.read(),autoTranscribe:false});
  const media = new Media("unused");
  media.record = async (_cwd,_settings,{ready})=>{
    const done = Promise.withResolvers<void>();
    ready(()=>done.resolve());
    await done.promise;
  };
  const frames:Parameters<Media["watch"]>[3][] = [];
  media.watch = async (_settings,target,signal,receive)=>{
    if (target === "display") throw new Error("denied");
    frames.push(receive);
    await new Promise<void>(resolve=>signal.addEventListener("abort",()=>resolve(),{once:true}));
  };
  const app = new Meetings(store,media,()=>{});
  app.record(id);
  await waitFor(()=>app.active?.phase,"recording");
  const recording = app.active!.recording, target = {id:123,pid:456};
  expect(()=>app.startAutomatic(recording,{...target,pid:0})).toThrow();
  expect(()=>app.startAutomatic(recording,null as never)).toThrow();
  expect(()=>app.startAutomatic(recording,undefined as never)).toThrow();
  app.startAutomatic(recording,target);
  expect(app.active?.automatic?.target).toBe("window");
  const first = app.active!.automatic!.id;
  const crop = {left:0,right:0.5,top:0,bottom:1};
  const frame = {created:Date.now(),image:Uint8Array.of(1),edit:{crop,image:Uint8Array.of(2)}};
  frames[0]!(frame);
  const shot = store.details(id).shots[0]!;
  expect(shot).toMatchObject({recording,crop,version:0,recognized:false});
  expect([...store.imageBytes(id,shot.id)]).toEqual([2]);
  expect([...store.imageBytes(id,shot.id,true)]).toEqual([1]);
  expect(()=>app.startAutomatic(recording,{id:0,pid:456},first)).toThrow();
  expect(app.active?.automatic?.id).toBe(first);
  const other = {id:124,pid:456};
  app.startAutomatic(recording,other,first);
  expect(app.active?.automatic?.window).toEqual(other);
  expect(()=>app.startAutomatic(recording,"display",first)).toThrow();
  const next = app.active!.automatic!.id;
  expect(next).not.toBe(first);
  app.stopAutomatic(recording,first);
  app.stopAutomatic("other",next);
  expect(app.active?.automatic?.id).toBe(next);
  frames[0]!(frame);
  expect(store.details(id).shots).toHaveLength(1);
  app.stopAutomatic(recording,next);
  app.startAutomatic(recording,"display");
  await waitFor(()=>app.active?.automatic,undefined);
  expect(app.state(id).errors[0]?.message).toContain("自動撮影を停止");
  expect(app.active?.phase).toBe("recording");
  app.stop(recording);
  await waitFor(()=>app.active,undefined);
  store.close();
});

test("panel and main share only the current recording's screen selection and capture lifecycle", async () => {
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const media = new Media("unused");
  const errors = new MeetingErrors(() => {});
  const app = new Meetings(store,media,()=>{},{errors});
  const panel = recordingControls(app);
  const main = recordingRequests(app,store);
  const window = {id:42,pid:120,name:"Private title"};
  const list = Promise.withResolvers<typeof window[]>();
  let lists = 0;
  media.captureWindows = async () => ++lists === 1 ? [window] : list.promise;
  const targets: unknown[] = [];
  media.watch = async (settings,target,signal) => {
    targets.push([target,settings.screenshotChange]);
    if (targets.length===1) throw new Error("Unavailable");
    await new Promise<void>(resolve => signal.addEventListener("abort",()=>resolve(),{once:true}));
  };
  media.record = async (_cwd,_settings,{ready}) => new Promise<void>(resolve => ready(resolve));
  store.preferences.save({...store.preferences.read(),autoTranscribe:false,screenshotChange:10,screenshotInterval:30});
  expect(()=>panel.captureWindows({recording:"absent"})).toThrow();
  app.record(id);
  const job = app.active!;
  const {recording} = job;
  expect(job.automatic?.target).toBe("display");
  await waitFor(()=>job.automatic,undefined);
  expect(errors.list(job.meeting)).toHaveLength(1);
  expect(()=>panel.captureWindows({recording:"stale"})).toThrow();
  expect(lists).toBe(0);
  expect(await panel.captureWindows({recording})).toEqual([window]);
  const stale = main.captureWindows({recording});
  store.preferences.save({...store.preferences.read(),screenshotChange:50});
  const target = {id:42,pid:120};
  await panel.startAutomatic({recording,target});
  expect(errors.list(job.meeting)).toEqual([]);
  expect(JSON.stringify(app.activity())).not.toContain(window.name);
  expect(()=>main.startAutomatic({recording,target:"display"})).toThrow();
  const during = panel.captureWindows({recording});
  await main.stopAutomatic({recording,capture:job.automatic!.id});
  const late = panel.captureWindows({recording});
  await panel.stop({recording});
  list.resolve([window]);
  expect(await stale).toEqual([]);
  expect(await during).toEqual([]);
  expect(await late).toEqual([]);
  expect(()=>panel.startAutomatic({recording,target})).toThrow();
  expect(targets).toEqual([["display",10],[target,10]]);
  await waitFor(()=>app.active,undefined);
});

test("screenshot stays with the requested meeting across selection changes and restart", async () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const media = new Media("unused");
  const pending = Promise.withResolvers<Uint8Array<ArrayBuffer>>();
  const encodings: unknown[] = [];
  media.screenshot = async (_signal, encoding) => {
    encodings.push(encoding);
    return {image: await pending.promise, created: 50};
  };
  const app = new Meetings(store, media, () => {});
  const id = createMeeting(store, "A");
  const capturing = app.capture(id);
  const other = createMeeting(store, "B");
  expect(app.state(other).meeting?.id).toBe(other);
  pending.resolve(new Uint8Array([255,216,255,217]));
  await capturing;
  expect(encodings).toEqual([{format:"webp",quality:80}]);
  store.close();
  const reopened = new Store(root);
  const shot = reopened.details(id).shots[0]!;
  expect(reopened.image(id, shot.id)).toBe("data:image/jpeg;base64,/9j/2Q==");
  expect(reopened.details(other).shots).toEqual([]);
  expect(() => reopened.image(other, shot.id)).toThrow();
  reopened.close();
});

test("a failed screenshot cannot cancel an in-flight transcript", async () => {
  const store = new Store(temporaryDirectory());
  const id = createMeeting(store, "会議");
  const recording = savedAudio(store, id);
  const result = Promise.withResolvers<Utterance[]>();
  const app = new Meetings(store, {
    record: async () => { throw new Error("unexpected recording"); },
    play: async () => { throw new Error("unexpected playback"); },
    transcribe: () => result.promise,
    screenshot: async () => { throw new Error("cancelled"); },
    captureWindows: async () => [],
    watch: async () => { throw new Error("unexpected automatic screenshot"); },
  }, () => {});
  app.transcribe(id, recording);
  await expect(app.capture(id)).rejects.toThrow("cancelled");
  expect(app.state().job?.phase).toBe("transcribing");
  result.resolve([{source:"system",startMs:10,endMs:20,text:"確定"}]);
  await waitFor(() => app.state().job, undefined);
  expect(store.lines(id, app.state().recordings[0]!.revisions[0]!.id).lines[0]?.text).toBe("確定");
  expect(app.state().shots).toEqual([]);
  store.close();
});

test("shot time links only to the active recording in the same meeting", () => {
  const store = new Store(temporaryDirectory());
  const a = createMeeting(store, "A"), b = createMeeting(store, "B");
  const {recording} = store.beginRecording(a);
  store.recordings.started(recording,1000);
  store.addShot(a,new Uint8Array([1]),1200);
  store.addShot(b,new Uint8Array([2]),1200);
  expect(store.details(a).shots[0]).toMatchObject({recording, offsetMs:200});
  expect(store.details(b).shots[0]?.recording).toBeNull();
  store.recordings.stopped(recording,1300);
  store.addShot(a,new Uint8Array([3]),1300);
  expect(store.details(a).shots[0]?.recording).toBeNull();
  store.recordings.finish(recording,"finished");
  store.addShot(a,new Uint8Array([4]),1400);
  store.addShot(a,new Uint8Array([5]),1250);
  const shots = store.details(a).shots;
  expect(shots[0]?.recording).toBeNull();
  expect(shots[2]).toMatchObject({recording,offsetMs:250});
  store.close();
});

test("automatic interruption cuts off screenshots before drain and retains delayed captures", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"会議");
  const {recording:rec} = store.beginRecording(id);
  store.recordings.started(rec,1000);
  const shot = (time:number) => store.addShot(id,new Uint8Array([1]),time);
  shot(1400);
  writeFileSync(join(root,rec,"capture.end"),"1300");
  shot(1500);
  expect(store.details(id).shots[0]?.recording).toBeNull();
  store.close();
  const reopened = new Store(root);
  reopened.addShot(id,new Uint8Array([1]),1200);
  expect(reopened.details(id).shots.map(s => s.recording)).toEqual([null,null,rec]);
  reopened.close();
});

for (const acquired of [false,true]) {
  test("quit waits for screenshot cleanup, acquired=" + acquired, async () => {
    const root = temporaryDirectory();
    const store = new Store(root);
    const id = createMeeting(store,"撮影");
    const media = new Media("unused");
    const cleanup = Promise.withResolvers<void>();
    let aborted = false;
    media.screenshot = async signal => {
      signal.addEventListener("abort",()=>{ aborted = true; });
      await cleanup.promise;
      if (!acquired) signal.throwIfAborted();
      return {image:new Uint8Array([1]),created:1};
    };
    const app = new Meetings(store,media,()=>{});
    const capture = app.capture(id).then(()=>true,()=>false);
    const pending = app.shutdown();
    expect(pending).toBeDefined();
    expect(aborted).toBeTrue();
    cleanup.resolve();
    await pending;
    expect(await capture).toBe(acquired);
    expect(app.shutdown()).toBeUndefined();
    store.close();
    const reopened = new Store(root);
    expect(reopened.details(id).shots).toHaveLength(acquired ? 1 : 0);
    reopened.close();
  });
}

test("display capture discards in-flight overlay changes and requires confirmed exclusions", async()=>{
  const root=temporaryDirectory(), helper=join(root,"helper");
  const started=join(root,"started"), release=join(root,"release");
  writeFileSync(helper,`#!/bin/sh
if [ "$1" = caption-overlay ]; then
  echo ready
  while read -r line; do :; done
  exit
fi
printf '%s' "$2" > "${root}/options"
read -r first
touch "${started}"
while [ ! -f "${release}" ]; do sleep 0.01; done
echo '{"created":1,"image":"AQ=="}'
read -r command
[ "$command" = discard ] || exit 1
read -r excluded
echo '{"created":2,"image":"Ag==","excluded":'\"$excluded\"'}'
read -r last
echo '{"created":3,"image":"Aw=="}'
read -r end
`,{mode:0o700});
  const stop=new AbortController(), captions=new AbortController();
  const frames:number[]=[];
  const settings={...defaultScreenshots,screenshotFormat:"jpeg" as const,screenshotQuality:70};
  const capture=new Media(helper).watch(settings,"display",stop.signal,frame=>frames.push(frame.created));
  await waitFor(()=>existsSync(started),true);
  expect(JSON.parse(readFileSync(join(root,"options"),"utf8")).encoding).toEqual({format:"jpeg",quality:70});
  const ready=Promise.withResolvers<void>();
  const overlay=floatingCaptions(helper,()=>({language:"ja",textSize:14}))(()=>({}),ready.resolve,captions.signal);
  try {
    await ready.promise;
    writeFileSync(release,"");
    await expect(capture).rejects.toThrow("字幕ウィンドウ");
    expect(frames).toEqual([2]);
  } finally {
    stop.abort();
    captions.abort();
    await overlay;
  }
  expect(captionProcessSnapshot()).toEqual([]);
});
