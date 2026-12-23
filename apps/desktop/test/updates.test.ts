import {expect, test} from "bun:test";
import {updateConfiguration} from "../bundle-updates";
import {appUpdates} from "../src/main/updates";
import type {UpdateStatus} from "../src/contract/updates";

test("only configured release channels embed a signed feed and require pre-extraction verification", () => {
  const url = "https://example.org/desktop/appcast.xml";
  const key = Buffer.alloc(32, 1).toString("base64");
  expect(updateConfiguration("dev", url, key)).toBeUndefined();
  expect(updateConfiguration("canary")).toBeUndefined();
  expect(() => updateConfiguration("stable", url)).toThrow();
  expect(() => updateConfiguration("stable", "http://example.org", key)).toThrow();
  expect(() => updateConfiguration("stable", url, "bad")).toThrow();
  expect(updateConfiguration("stable", url, key)).toMatchObject({SURequireSignedFeed:true,
    SUVerifyUpdateBeforeExtraction:true, SUAutomaticallyUpdate:false, SUFeedURL:url, SUPublicEDKey:key});
});

test("an installation cannot race a recording, an unsaved view, or a second restart", async () => {
  let busy = true;
  let canLock = false;
  let notify!: (next: UpdateStatus) => void;
  let locks = 0, checks = 0, restarts = 0;
  const gate = Promise.withResolvers<boolean>();
  const states: UpdateStatus[] = [];
  const updates = appUpdates({busy:() => busy, changed:next => states.push(next),
    lockView:async () => ++locks === 2 ? gate.promise : canLock});
  await expect(updates.requests.checkForUpdates()).rejects.toThrow();
  await updates.start(async changed => {
    notify = changed;
    return {check:() => checks++, restart:() => restarts++};
  });
  notify("available");
  await updates.requests.checkForUpdates();
  expect(checks).toBe(1);
  notify("ready");
  expect(locks).toBe(0);
  busy = false;
  await expect(updates.requests.checkForUpdates()).rejects.toThrow();
  const pending = updates.requests.checkForUpdates();
  busy = true;
  gate.resolve(true);
  await expect(pending).rejects.toThrow();
  expect(restarts).toBe(0);
  expect(states.at(-1)).toBe("ready");
  canLock = true;
  busy = false;
  await Promise.all([updates.requests.checkForUpdates(), updates.requests.checkForUpdates()]);
  expect(restarts).toBe(1);
  expect(updates.status).toBe("restarting");
  expect(states.at(-1)).toBe("restarting");
  notify("idle");
  expect(updates.requests.updateStatus()).toBe("idle");
});
