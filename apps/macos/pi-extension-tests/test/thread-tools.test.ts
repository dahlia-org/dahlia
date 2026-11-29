import assert from "node:assert/strict";
import { test } from "node:test";
import { omnigentTools, registerThreadTools, threadTools } from "../../Sources/Dahlia/PiExtension/thread-tools.ts";

test("thread tools forward only their registered method and original parameters", async () => {
  const registered = [];
  const calls = [];
  registerThreadTools({ registerTool: (tool) => registered.push(tool) }, async (...args) => { calls.push(args); return { ok: true }; });
  assert.deepEqual(registered.map((tool) => tool.name), threadTools.map((tool) => tool.name));
  assert.equal(registered.length, 11);
  for (const tool of registered) {
    const params = { input: "hello", thread_id: "other" };
    const context = {};
    const result = await tool.execute("call", params, undefined, undefined, context);
    assert.deepEqual(calls.at(-1), [context, tool.name, params]);
    assert.deepEqual(JSON.parse(result.content[0].text), { ok: true });
    assert.equal(tool.parameters.additionalProperties, false);
  }
  assert.equal(threadTools.some((t) => /delete|approve/.test(t.name)), false);
});

test("omnigent tools forward to their same-named bridge methods", async () => {
  const registered = [];
  const calls = [];
  registerThreadTools({ registerTool: (tool) => registered.push(tool) }, async (...args) => { calls.push(args); return { ok: true }; }, omnigentTools);
  assert.deepEqual(registered.map((tool) => tool.name), ["omni_list_agents", "omni_list_sessions", "omni_create_session", "omni_get_session"]);
  for (const tool of registered) {
    await tool.execute("call", {}, undefined, undefined, {});
    assert.equal(calls.at(-1)[1], tool.name.replace("dah_", ""));
    assert.equal(tool.parameters.additionalProperties, false);
  }
});

test("thread tools that start or add to another thread's run carry the calling tool's traceparent", async () => {
  const registered = [];
  const calls = [];
  const traceparent = "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01";
  const key = Symbol.for("pi-otel-exporter");
  globalThis[key] = { traceparent: (id) => (id === "call" ? traceparent : undefined), link: () => {} };
  try {
    registerThreadTools({ registerTool: (tool) => registered.push(tool) }, async (...args) => { calls.push(args); return {}; });
    for (const tool of registered) await tool.execute("call", { thread_id: "other" }, undefined, undefined, {});
    const sent = Object.fromEntries(calls.map(([, method, params]) => [method, params]));
    for (const method of ["thread_launch", "delegate_task", "thread_send"]) assert.deepEqual(sent[method], { thread_id: "other", traceparent });
    for (const method of ["thread_list", "thread_read", "task_status"]) assert.deepEqual(sent[method], { thread_id: "other" });
  } finally {
    delete globalThis[key];
  }
});
