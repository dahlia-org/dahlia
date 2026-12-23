import { expect, test } from "bun:test";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

test("dismissal targets one occurrence, even when the same message recurs in two meetings", () => {
  const notified: string[] = [];
  const errors = new MeetingErrors(id => notified.push(id));
  errors.report("first", "mic", "入力エラー");
  const stale = errors.get("first", "mic")!;
  errors.report("first", "mic", stale.message);
  errors.report("first", "system", stale.message);
  errors.report("second", "mic", stale.message);
  const current = errors.get("first", "mic")!;
  expect(current.checkAccess).toBe(true);
  errors.report("third", "transcription", stale.message);
  expect(errors.get("third", "transcription")?.checkAccess).toBe(false);
  errors.dismiss({id: "first", errorId: stale.id});
  errors.dismiss({id: "second", errorId: current.id});
  expect(notified).toEqual([]);
  expect(errors.list("first")).toHaveLength(2);
  errors.dismiss({id: "first", errorId: current.id});
  errors.dismiss({id: "first", errorId: current.id});
  expect(notified).toEqual(["first"]);
  expect(errors.list("first")).toEqual([errors.get("first", "system")!]);
  expect(errors.list("second")).toHaveLength(1);
});

test("the panel only sees and dismisses current session warnings, not previous or unrelated errors", () => {
  const errors = new MeetingErrors(() => {});
  const job = {meeting:"first", recording:"current", phase:"recording" as const};
  errors.report("first", "mic", "old", "previous");
  errors.report("first", "summary", "summary", "current");
  errors.report("first", "system", "failed", "current");
  errors.report("first", "liveTranscript", "speech", "current");
  errors.report("first", "liveCanvas", "canvas", "current");
  errors.report("second", "system", "other", "current");
  const visible = errors.forPanel(job);
  expect(visible.map(error=>error.message)).toEqual(["failed","speech","canvas"]);
  const stale = visible[0]!;
  errors.report("first", "system", "again", "current");
  for (const error of [stale,errors.get("first","summary")!,errors.get("first","mic")!,errors.get("second","system")!]) {
    errors.dismissFromPanel(job,{id:"first",errorId:error.id});
  }
  errors.dismissFromPanel(undefined,{id:"first",errorId:visible[1]!.id});
  expect(errors.list("first")).toHaveLength(5);
  errors.dismissFromPanel(job,{id:"first",errorId:visible[1]!.id});
  expect(errors.forPanel(job).map(error=>error.message)).toEqual(["again","canvas"]);
});

test("only a ready recording clears its own start failure; dismissing warnings leaves capture running", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  store.preferences.save({...store.preferences.read(), autoTranscribe: false});
  const errors = new MeetingErrors(() => {});
  const media = new Media("unused");
  media.record = async () => { throw new Error("開始できません"); };
  const meetings = new Meetings(store, media, () => {}, {errors});
  meetings.record(id);
  await waitFor(() => meetings.active, undefined);
  expect(meetings.state(other).errors).toEqual([]);
  const failure = meetings.state(id).errors[0]!;
  expect(failure.message).toBe("開始できません");
  meetings.record(other);
  await waitFor(() => meetings.active, undefined);
  expect(meetings.state(id).errors).toEqual([failure]);
  const start = Promise.withResolvers<void>();
  const stop = Promise.withResolvers<void>();
  media.record = async (_cwd, _settings, {ready,trackFailed}) => {
    await start.promise;
    ready(stop.resolve);
    trackFailed("mic", "中断");
    await stop.promise;
  };
  meetings.record(id);
  expect(meetings.state(id).errors).toEqual([failure]);
  start.resolve();
  await waitFor(() => meetings.active?.phase, "recording");
  const warnings = meetings.state(id).errors;
  expect(warnings.map(error => error.message)).toEqual(["マイク：中断"]);
  expect(errors.forPanel(meetings.active!)).toEqual(warnings);
  errors.dismiss({id, errorId: warnings[0]!.id});
  expect(meetings.state(id).errors).toEqual([]);
  expect(meetings.state(other).errors[0]?.message).toBe(failure.message);
  expect(meetings.active?.phase).toBe("recording");
  meetings.stop(meetings.active!.recording);
  await waitFor(() => meetings.active, undefined);
});
