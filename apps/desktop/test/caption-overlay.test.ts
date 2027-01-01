import { expect, test } from "bun:test";
import type { RecordingJob } from "../src/contract/media";
import { defaultRecording } from "../src/contract/recording-preferences";
import { RecordingMonitor } from "../src/main/recording-monitor";
import type { CaptionDisplay, CaptionPreview } from "../src/platform/floating-captions";
import { LibraryFixture } from "./fixtures/library";

test("live captions start disabled and default to four Mac audio utterances when recording both inputs", () => {
  using fixture = new LibraryFixture();
  expect(fixture.store.preferences.read()).toMatchObject({live:false, subtitleSegments:4, subtitleSource:"system"});
  const {job, captions, windows, monitor} = setup(fixture);
  captions.receive("mic", [{text:"マイク", partial:true}], "");
  captions.receive("system", [{text:"会議", partial:true}], "");
  expect(job.source).toBe("both");
  expect(windows[0]!.read()).toEqual({system:[{text:"会議", partial:true}]});
  monitor.stop();
});

function setup(fixture: LibraryFixture, overrides: Partial<typeof defaultRecording> = {}) {
  const windows: {read: () => CaptionPreview; ready: () => void; signal: AbortSignal; exit: () => void; fail: () => void}[] = [];
  const display: CaptionDisplay = (read, ready, signal) => {
    const done = Promise.withResolvers<void>();
    windows.push({read, ready, signal, exit: done.resolve, fail: () => done.reject(new Error("private failure"))});
    return done.promise;
  };
  const warnings: string[] = [];
  const changes: (string | undefined)[] = [];
  const options = {...defaultRecording, live:true, ...overrides};
  const job: RecordingJob = {meeting: fixture.id, recording: crypto.randomUUID(), phase: "recording", source: options.source};
  const monitor = new RecordingMonitor(job, fixture.store.live, (_, message) => warnings.push(message),
    restored => changes.push(restored), display);
  let revision = "", inputRevision = "";
  monitor.ready(options, fixture.root, {
    resume:async () => {},
    changeCaptions:async change => { revision = change.revision; },
    changeInput:async change => { inputRevision = change.revision; },
  });
  const captions = monitor.captions;
  const show = (recording = job.recording) => captions.setOverlay({action: "show", recording});
  const hide = (overlay: string) => captions.setOverlay({action: "hide", recording: job.recording, overlay});
  async function change(locale:string|null, applied=true) {
    await captions.change({recording:job.recording, expected:job.captionControl!.revision, locale});
    captions.acknowledged(revision, applied);
  }
  async function system(enabled:boolean) {
    await monitor.inputs.change({recording:job.recording,expected:job.inputs!.revision,source:"system",enabled});
    monitor.inputs.acknowledged("system", inputRevision, true);
  }
  return {job, monitor, captions, windows, warnings, changes, show, hide, change, system};
}

test("caption toggles follow confirmed inputs and preserve the overlay during manual switches", async () => {
  using fixture = new LibraryFixture();
  const {job, monitor, windows, change, system} = setup(fixture);
  await system(false);
  expect(job.live).toBe("mic");
  expect(windows[0]!.signal.aborted).toBeFalse();
  await change(null);
  await change("ja-JP");
  expect(job.live).toBe("mic");
  await change(null);
  await system(true);
  expect(job.live).toBeUndefined();
  await change("ja-JP");
  expect(job.live).toBe("system");
  monitor.stop();
});

test("floating captions need a current recording with enabled captions", () => {
  using fixture = new LibraryFixture();
  expect(() => setup(fixture, {live: false}).show()).toThrow();
  const {job, windows, show} = setup(fixture);
  expect(windows).toHaveLength(1);
  expect(() => show("previous")).toThrow();
  job.phase = "stopping";
  expect(() => show()).toThrow();
  expect(windows).toHaveLength(1);
});

test("only a successful off-to-on transition reopens manually closed captions", async () => {
  using fixture = new LibraryFixture();
  const {job, windows, hide, change, monitor} = setup(fixture);
  hide(job.captionOverlay!.id);
  await change("en-US");
  expect(job.captionOverlay).toBeUndefined();
  await change(null);
  await change("ja-JP", false);
  expect(windows).toHaveLength(1);
  await change("ja-JP");
  expect(windows).toHaveLength(2);
  expect(job.captionOverlay).toBeDefined();
  await change(null);
  expect(windows[1]!.signal.aborted).toBe(true);
  monitor.stop();
});

test("late readiness, failure and hide from a previous caption window cannot affect its replacement", async () => {
  using fixture = new LibraryFixture();
  const {job, show, hide, windows, warnings, changes} = setup(fixture);
  show();
  expect(windows).toHaveLength(1);
  const first = job.captionOverlay!.id;
  hide(first);
  expect(windows[0]!.signal.aborted).toBe(true);
  show();
  hide(first);
  windows[0]!.ready();
  windows[0]!.fail();
  await Promise.resolve();
  expect(job.captionOverlay!.id).not.toBe(first);
  expect(job.captionOverlay!.ready).toBe(false);
  expect(warnings).toEqual([]);
  windows[1]!.ready();
  expect(job.captionOverlay!.ready).toBe(true);
  windows[1]!.exit();
  await Promise.resolve();
  expect(job.captionOverlay).toBeUndefined();
  expect(changes).toEqual(["captionOverlay", undefined, "captionOverlay", undefined, undefined]);
  expect(job.phase).toBe("recording");
});

test("unavailable translations yield one status across both inputs, separate from speech", () => {
  using fixture = new LibraryFixture();
  const {captions, monitor} = setup(fixture, {subtitleSource:"both"});
  const failed = {text:"one", partial:false, translationFailed:true};
  captions.receive("mic", [failed], "");
  captions.receive("system", [failed,{...failed,text:"two"}], "");
  expect(captions.lines()).toEqual({mic:"one", system:"one\ntwo", translationUnavailable:true});
  captions.receive("system", [{text:"next",partial:true,translation:"次"}], "");
  expect(captions.lines().translationUnavailable).toBeTrue();
  monitor.inputs.failed("mic","lost");
  expect(captions.lines()).toEqual({system:"next\n次"});
  monitor.stop();
});

test("translations from prior selections are ignored; interruptions remove only the unavailable source", async () => {
  using fixture = new LibraryFixture();
  const {job, monitor, captions, windows, show, changes} = setup(fixture, {subtitleSource:"both"});
  show();
  const overlay = windows[0]!;
  overlay.ready();
  captions.receive("system", [{text:"こんにちは", partial:true}], "");
  const previous = overlay.read();
  captions.receive("mic", [{text:"はい", partial:true}], "");
  captions.receive("system", [{text:"またね", partial:true}], "");
  captions.receive("system", [{text:"こんにちは", partial:false, translation:"Hello"}], "old");
  expect(captions.lines()).toEqual({system: "またね", mic: "はい"});
  expect(previous).toEqual({system: [{text: "こんにちは", partial:true}]});
  captions.receive("system", [{text:"またね", partial:true, translation:"See you"}], "");
  expect(changes).toHaveLength(2);
  expect(captions.lines().system).toBe("またね\nSee you");
  monitor.inputs.failed("mic", "disconnected");
  captions.receive("mic", [{text:"delayed", partial:true}], "");
  expect(overlay.read()).toEqual({system: [{text: "またね", partial:true, translation: "See you"}]});
  expect(overlay.signal.aborted).toBe(false);
  await monitor.inputs.resumeInput(job.recovery!.id);
  monitor.inputs.resumed("mic");
  expect(overlay.read().mic).toBeUndefined();
  captions.receive("mic", [{text:"復帰", partial:true}], "");
  expect(overlay.read().mic?.[0]?.text).toBe("復帰");
  monitor.stopInputs();
  captions.receive("mic", [{text:"late", partial:true}], "");
  expect(overlay.signal.aborted).toBe(true);
  expect(overlay.read()).toEqual({});
  expect(captions.lines()).toEqual({});
  expect(job.captionOverlay).toBeUndefined();
  overlay.exit();
});

test("loss of the only caption source closes the overlay and recovery does not reopen it", async () => {
  using fixture = new LibraryFixture();
  const {job, monitor, windows, show} = setup(fixture, {subtitleSource: "mic"});
  show();
  monitor.inputs.failed("mic", "lost");
  expect(windows[0]!.signal.aborted).toBe(true);
  expect(job.source).toBe("system");
  expect(() => show()).toThrow();
  await monitor.inputs.resumeInput(job.recovery!.id);
  monitor.inputs.resumed("mic");
  expect(job.live).toBe("mic");
  expect(job.captionOverlay).toBeUndefined();
  expect(windows).toHaveLength(1);
  windows[0]!.exit();
});

test("display failure leaves audio and inline captions live and can be retried", async () => {
  using fixture = new LibraryFixture();
  const {job, monitor, captions, show, warnings, windows} = setup(fixture, {source:"mic"});
  show();
  windows[0]!.fail();
  await Promise.resolve();
  expect(warnings).toEqual(["字幕ウィンドウを開けませんでした。録音は続いています。"]);
  expect(monitor.inputs.interrupted).toBe(false);
  expect(job.captionOverlay).toBeUndefined();
  captions.receive("mic", [{text:"継続", partial:true}], "");
  expect(captions.lines()).toEqual({mic: "継続"});
  show();
  expect(windows[1]!.read().mic?.[0]?.text).toBe("継続");
  monitor.stop();
  windows[1]!.exit();
});
