import assert from "node:assert/strict";
import { test } from "node:test";
import { registerLearningTools, registerContextUpdates } from "../../Sources/Dahlia/PiExtension/learning-tools.ts";

test("schedule grants use the active MCP source and retain builtin compatibility", async () => {
  const previous = process.env.DAHLIA_PI_MCP_SERVERS;
  process.env.DAHLIA_PI_MCP_SERVERS = JSON.stringify(["gmail", "dahlia"]);
  try {
    for (const source of [undefined, "/extensions/dahlia-mcp.ts"]) {
      const path = source ?? "builtin:mcp";
      const tool = (name: string, server = "gmail", readOnlyHint = true, origin = path) => ({
        name, sourceInfo: { path: origin }, namespace: { aliases: [server] }, annotations: { readOnlyHint },
      });
      const registered: any[] = [];
      const payloads: any[] = [];
      registerLearningTools({
        registerTool: (entry: any) => registered.push(entry),
        getAllTools: () => [
          tool("mcp__gmail__search"), tool("mcp__gmail__send", "gmail", false),
          tool("mcp__foreign__search", "foreign"), tool("imposter", "gmail", true, "/other.ts"),
          tool("mcp__dahlia__get_meetings", "dahlia"), tool("mcp__dahlia__delete_meeting", "dahlia"),
        ],
      }, async (_ctx: any, _method: string, payload: any) => { payloads.push(payload); return {}; }, async () => {}, source);
      for (const action of ["create", "update", "resume"]) {
        await registered.find((entry) => entry.name === "cronjob").execute("call", { action }, undefined, undefined, {});
      }
      for (const payload of payloads) {
        assert.deepEqual(payload._readOnlyTools, ["mcp__gmail__search", "mcp__dahlia__get_meetings"]);
      }
    }
  } finally {
    if (previous === undefined) delete process.env.DAHLIA_PI_MCP_SERVERS;
    else process.env.DAHLIA_PI_MCP_SERVERS = previous;
  }
});

test("an agent gets its own memory schema and other chats keep Hermes's, told when memory reaches them", () => {
  const previous = process.env.DAHLIA_PI_PROFILE;
  const memoryFor = (profile: string | undefined) => {
    if (profile === undefined) delete process.env.DAHLIA_PI_PROFILE;
    else process.env.DAHLIA_PI_PROFILE = profile;
    const registered: any[] = [];
    registerLearningTools({ registerTool: (entry: any) => registered.push(entry), getAllTools: () => [] }, async () => ({}), async () => {});
    return registered.find((entry) => entry.name === "memory");
  };
  try {
    const chat = memoryFor(undefined);
    assert.deepEqual(chat.parameters.properties.target.enum, ["memory", "user"]);
    assert.deepEqual(chat.parameters.properties.operations.items.properties.action.enum, ["add", "patch", "remove"]);
    assert.match(chat.description, /reaches every conversation from its next message/);
    assert.doesNotMatch(chat.description, /injected into every future turn/);

    const agent = memoryFor("bot");
    assert.deepEqual(agent.parameters.properties.target.enum, ["agent", "user", "memory"]);
    assert.deepEqual(agent.parameters.properties.operations.items.properties.action.enum, ["add", "patch", "remove", "move"]);
    assert.deepEqual(agent.parameters.properties.operations.items.properties.to.enum, ["agent", "user", "memory"]);
    assert.match(agent.description, /whole current text/);
    assert.doesNotMatch(agent.description, /skill_manage/);
  } finally {
    if (previous === undefined) delete process.env.DAHLIA_PI_PROFILE;
    else process.env.DAHLIA_PI_PROFILE = previous;
  }
});

test("context updates follow command expansion and never transform raw command arguments", async () => {
  const handlers = new Map<string, any>();
  const calls: string[] = [];
  registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async (_ctx: any, method: string) => {
    calls.push(method);
    return "[Dahlia: saved memory changed]\nshort answers";
  });
  assert.deepEqual([...handlers.keys()], ["before_agent_start"]);
  for (const prompt of ["expanded /learn request\nwith notes", "expanded skill content", "expanded template content"]) {
    const event = { prompt };
    const result = await handlers.get("before_agent_start")(event, {});
    assert.equal(event.prompt, prompt);
    assert.deepEqual(result.message, { customType: "dahlia-context-update", content: "[Dahlia: saved memory changed]\nshort answers", display: false });
  }
  assert.deepEqual(calls, ["context_update", "context_update", "context_update"]);
  registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => null);
  assert.equal(await handlers.get("before_agent_start")({}, {}), undefined);
});
