import assert from "node:assert/strict";
import { test } from "node:test";
import { registerSettingsTools, settingsTools } from "../../Sources/Dahlia/PiExtension/settings-tools.ts";

function register(answers: Record<string, any>, approve: (ctx: any, name: string, payload: any) => Promise<any>) {
  const tools = new Map<string, any>();
  const calls: { method: string; payload: any }[] = [];
  registerSettingsTools(
    { registerTool: (tool: any) => tools.set(tool.name, tool) },
    async (_ctx: any, method: string, payload: any) => {
      calls.push({ method, payload });
      return answers[method];
    },
    approve,
  );
  return { tools, calls };
}

const run = (tool: any, args: any, ctx: any = {}) =>
  tool.execute("call", args, new AbortController().signal, undefined, ctx).then((result: any) => JSON.parse(result.content[0].text));

test("the three settings tools are registered and search goes straight to Dahlia", async () => {
  const { tools, calls } = register({ settings_search: { settings: [] } }, async () => undefined);
  assert.deepEqual([...tools.keys()], settingsTools);
  assert.deepEqual(settingsTools, ["settings_search", "settings_set", "settings_open"]);
  assert.deepEqual(await run(tools.get("settings_search"), { query: "dark" }), { settings: [] });
  assert.deepEqual(calls, [{ method: "settings_search", payload: { query: "dark" } }]);
});

test("a change goes through the chat's approval before Dahlia writes it", async () => {
  const approval = { kind: "confirmation", title: "Change settings", message: "Appearance: light → dark", arguments: {} };
  const approvals: any[] = [];
  const { tools, calls } = register({
    settings_prepare: { request_id: "r1", approval },
    settings_commit: { results: [{ id: "appearance.theme", status: "applied" }] },
  }, async (_ctx, name, payload) => { approvals.push({ name, payload }); });
  const result = await run(tools.get("settings_set"), { changes: [{ id: "appearance.theme", value: "dark" }] });
  assert.deepEqual(approvals, [{ name: "settings_set", payload: approval }]);
  assert.deepEqual(calls.map((call) => call.method), ["settings_prepare", "settings_commit"]);
  assert.deepEqual(calls[1].payload, { request_id: "r1", approved: true });
  assert.equal(result.results[0].status, "applied");
});

test("a blocked, declined, or stopped change is committed as not approved", async () => {
  for (const [approve, ctx] of [
    [async () => ({ block: true, reason: "The user declined this tool call." }), {}],
    [async () => undefined, { signal: { aborted: true } }],
  ] as const) {
    const { tools, calls } = register({
      settings_prepare: { request_id: "r1", approval: {} },
      settings_commit: { declined: true },
    }, approve);
    await run(tools.get("settings_set"), { changes: [{ id: "appearance.theme", value: "dark" }] }, ctx);
    assert.deepEqual(calls[1].payload, { request_id: "r1", approved: false });
  }
});

test("a change Dahlia refuses never asks for approval", async () => {
  let asked = false;
  const refusal = { error: "general.audioRetention is not one you may change.", why_not: "A change can lose data." };
  const { tools, calls } = register({ settings_prepare: refusal }, async () => { asked = true; });
  assert.deepEqual(await run(tools.get("settings_set"), { changes: [{ id: "general.audioRetention", value: 30 }] }), refusal);
  assert.equal(asked, false);
  assert.deepEqual(calls.map((call) => call.method), ["settings_prepare"]);
});


test("cancelling the tool while approval is pending never approves the write", async () => {
  const controller = new AbortController();
  const { tools, calls } = register({
    settings_prepare: { request_id: "r1", approval: {} },
    settings_commit: { declined: true },
  }, async (ctx) => {
    assert.equal(ctx.signal, controller.signal);
    controller.abort();
  });
  await tools.get("settings_set").execute("call", {}, controller.signal, undefined, {});
  assert.deepEqual(calls[1].payload, { request_id: "r1", approved: false });
});
