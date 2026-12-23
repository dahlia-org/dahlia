import { afterEach, expect } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Store } from "../../src/storage/store";

export function temporaryDirectories() {
  const roots: string[] = [];
  afterEach(() => {
    for (const path of roots.splice(0)) rmSync(path, {recursive: true, force: true});
  });
  return () => {
    const path = mkdtempSync(join(tmpdir(), "dahlia-bun-"));
    roots.push(path);
    return path;
  };
}

export function createMeeting(store: Store, title: string) {
  const id = crypto.randomUUID();
  store.materialize({id, title, created: Date.now(), note: ""});
  return id;
}

export function microphoneAudio(store: Store, id: string) {
  const {recording, directory} = store.beginRecording(id, undefined, "mic");
  writeFileSync(join(directory, "mic.caf"), "audio");
  writeFileSync(join(directory, "mic.start"), "0");
  return recording;
}

export function savedAudio(store: Store, id: string) {
  const recording=microphoneAudio(store,id);
  store.recordings.finish(recording, "finished");
  return recording;
}

export async function waitFor(read: () => unknown, expected: unknown) {
  for (let attempt = 0; attempt < 200 && read() !== expected; attempt++) await Bun.sleep(10);
  expect(read()).toBe(expected);
}
