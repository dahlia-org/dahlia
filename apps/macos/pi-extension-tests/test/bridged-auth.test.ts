import assert from "node:assert/strict";
import { test } from "node:test";
import { useBridgedCredentials } from "../../Sources/Dahlia/PiExtension/bridged-auth.ts";

test("session startup waits for every process-only credential override", async () => {
  const calls: string[] = [];
  let finish!: () => void;
  const pending = new Promise<void>((resolve) => { finish = resolve; });
  let ready = false;
  const startup = useBridgedCredentials({
    async setRuntimeApiKey(provider: string, key: string) {
      assert.equal(key, "dahlia-bridge");
      calls.push(provider);
      if (provider === "first.example") await pending;
    },
  }, ["first.example", "second.example"]).then(() => { ready = true; });
  assert.equal(ready, false);
  assert.deepEqual(calls, ["first.example"]);
  finish();
  await startup;
  assert.equal(ready, true);
  assert.deepEqual(calls, ["first.example", "second.example"]);
});

test("a process without bridged providers leaves standalone credentials alone", async () => {
  await useBridgedCredentials(new Proxy({}, { get() { throw new Error("unexpected runtime access"); } }), []);
});

test("an override failure is reported instead of silently using stored credentials", async () => {
  const failure = new Error("override failed");
  await assert.rejects(useBridgedCredentials({
    async setRuntimeApiKey() { throw failure; },
  }, ["workspace.example"]), failure);
});
