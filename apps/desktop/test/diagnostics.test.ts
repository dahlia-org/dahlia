import { expect, test } from "bun:test";
import { readdirSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { AudioUsage, DiagnosticEntry } from "../src/contract/diagnostics";
import { audioUsageMonitor } from "../src/main/audio-usage";
import { diagnosticLog } from "../src/main/diagnostic-log";
import { MeetingErrors } from "../src/main/meeting-errors";
import { diagnosticFile } from "../src/platform/diagnostic-file";
import { diagnosticRows, filterLog } from "../src/ui/settings/diagnostic-entries";
import { temporaryDirectories } from "./fixtures/meetings";

const directory = temporaryDirectories();

test("log filtering uses the displayed language and normalizes character width and case", () => {
  const entries: DiagnosticEntry[] = [{at:1, event:"launch"}, {at:2, event:"issue:mic"}];
  const rows = diagnosticRows(entries, "en");
  expect(filterLog(rows, " ＤＡＨＬＩＡ ", false)).toEqual([rows[0]]);
  expect(filterLog(rows, "Dahlia", true)).toEqual([]);
  expect(filterLog(rows, "", true)).toEqual([rows[1]]);
  expect(filterLog(diagnosticRows(entries, "ja"), "ﾏｲｸ", false)[0]?.message).toBe("マイク入力の問題");
});

test("the local log retains only fixed events across launches and erases its on-disk copy", async () => {
  const root = directory();
  const path = join(root, "diagnostics.log");
  writeFileSync(path, "1 launch\ninvalid\n2 private\n0 issue:start\n3 starting free-text\n4 issue:system\n");
  const file = diagnosticFile(root);
  const log = diagnosticLog(file, () => {});
  const errors = new MeetingErrors(() => {}, source => log.record(`issue:${source}`));
  log.phase("starting");
  log.phase("recording");
  log.phase("recording");
  errors.report("private-meeting", "mic", "private input", "private-recording");
  log.phase("stopping");
  log.phase("transcribing");
  log.phase();
  log.phase();
  await log.settled();
  const saved = await file.read();
  expect(saved.map(entry => entry.event)).toEqual(["launch", "issue:system", "launch", "starting", "recording",
    "issue:mic", "stopping", "transcribing", "finished"]);
  expect(await Bun.file(path).text()).not.toContain("private");
  expect(statSync(path).mode & 0o777).toBe(0o600);
  expect(readdirSync(root)).toEqual(["diagnostics.log"]);
  let copied = "";
  const next = diagnosticLog(file, text => copied = text);
  const snapshot = await next.requests.diagnosticLog({});
  expect(snapshot?.entries.slice(0, -1)).toEqual(saved);
  expect(await next.requests.diagnosticLog({revision: snapshot?.revision})).toBeNull();
  await next.requests.copyDiagnosticLog({text:"filtered selection"});
  expect(copied).toBe("filtered selection");
  expect((await next.requests.clearDiagnosticLog({})).entries).toEqual([]);
  expect(await file.read()).toEqual([]);
});

test("bursts coalesce without delaying recording or queueing an unbounded log", async () => {
  const wait = Promise.withResolvers<void>();
  const writes: DiagnosticEntry[][] = [];
  const log = diagnosticLog({read:async () => [], write:async entries => {
    writes.push(entries);
    await wait.promise;
  }}, () => {});
  await log.requests.diagnosticLog({});
  for (let count = 0; count < 2200; count++) log.record("issue:mic");
  log.record("finished");
  expect(writes).toHaveLength(1);
  expect((await log.requests.diagnosticLog({}))?.entries).toHaveLength(2000);
  wait.resolve();
  await log.settled();
  expect(writes).toHaveLength(2);
  expect(writes[1]).toHaveLength(2000);
  expect(writes[1].at(-1)?.event).toBe("finished");
});

test("disk errors leave local events usable and visible without exposing an exception", async () => {
  const fail = async () => { throw new Error("private path"); };
  const log = diagnosticLog({read:fail,write:fail}, () => {});
  await log.settled();
  const result = await log.requests.diagnosticLog({});
  expect(result?.temporary).toBe(true);
  expect(result?.entries[0].event).toBe("launch");
  expect(JSON.stringify(result)).not.toContain("private");
  expect((await log.requests.clearDiagnosticLog({})).temporary).toBe(true);
});

test("audio activity reports transitions, expires on failure and isolates each view", async () => {
  const samples: {signal:AbortSignal; receive:(sample:AudioUsage | null) => void}[] = [];
  const monitor = audioUsageMonitor((signal, receive) => {
    samples.push({signal, receive});
    return new Promise(resolve => signal.addEventListener("abort", () => resolve(), {once:true}));
  });
  const first = {id:crypto.randomUUID()};
  const next = {id:crypto.randomUUID()};
  const {startAudioUsage, audioUsage, stopAudioUsage} = monitor.requests;
  expect(samples).toHaveLength(0);
  await startAudioUsage(first);
  samples[0].receive({input:["Zoom"], output:[]});
  samples[0].receive({input:["Zoom"], output:[]});
  samples[0].receive({input:[], output:["Zoom"]});
  expect((await audioUsage(first))?.changes.map(({direction, active}) => [direction,active]))
    .toEqual([["input",true],["input",false],["output",true]]);
  await startAudioUsage(next);
  expect(samples[0].signal.aborted).toBe(true);
  samples[0].receive({input:["Chrome"],output:[]});
  await stopAudioUsage(first);
  expect(await audioUsage(first)).toBeNull();
  expect((await audioUsage(next))?.changes).toEqual([]);
  for (let index = 0; index < 110; index++) samples[1].receive({input:index % 2 ? [] : ["Zoom"],output:[]});
  expect((await audioUsage(next))?.changes).toHaveLength(100);
  samples[1].receive(null);
  expect(await audioUsage(next)).toBeNull();
  expect(samples[1].signal.aborted).toBe(true);
  await startAudioUsage(first);
  monitor.shutdown();
  expect(samples[2].signal.aborted).toBe(true);
  expect(await audioUsage(first)).toBeNull();
  expect(() => startAudioUsage(next)).toThrow();
});
