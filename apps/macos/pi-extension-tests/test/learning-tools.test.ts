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
    return { memory: "[Dahlia: saved memory changed]\nshort answers" };
  });
  assert.deepEqual([...handlers.keys()], ["before_agent_start", "context"]);
  for (const prompt of ["expanded /learn request\nwith notes", "expanded skill content", "expanded template content"]) {
    const event = { prompt };
    assert.equal(await handlers.get("before_agent_start")(event, {}), undefined);
    assert.equal(event.prompt, prompt);
    const input = handlers.get("context")({ messages: [] });
    assert.equal(input.messages[0].content, "[Dahlia: saved memory changed]\nshort answers");
  }
  assert.deepEqual(calls, ["context_update", "context_update", "context_update"]);
});

test("memory corrections are request-scoped and absent after disable and same-history resume", async () => {
  const fact = "DISTINCTIVE_SETTINGS_FACT: send reports to team B";
  const soul = "[Dahlia: SOUL.md updated] Use bullet points";
  let update: any = { memory: fact, soul };
  function processWithCurrentSettings() {
    const handlers = new Map<string, any>();
    registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => update);
    return handlers;
  }
  const enabled = processWithCurrentSettings();
  const start = await enabled.get("before_agent_start")({}, {});
  assert.deepEqual(start.message, { customType: "dahlia-soul-update", content: soul, display: false });
  // Pi persists before_agent_start messages. Its context hook only transforms a provider request's copy.
  const history = [{ role: "user", content: "hello", timestamp: 1 }, { role: "custom", ...start.message, timestamp: 2 }];
  const persisted = JSON.stringify(history);
  for (let attempt = 0; attempt < 2; attempt++) {
    const request = enabled.get("context")({ messages: history });
    assert.equal(request.messages.length, history.length + 1);
    assert.equal(request.messages.at(-1).content, fact);
    assert.equal(JSON.stringify(history), persisted);
  }
  // Pi's same-session reload re-registers extensions. Swift must supply the current correction again on each turn.
  update = { memory: fact };
  const reloaded = processWithCurrentSettings();
  assert.equal(await reloaded.get("before_agent_start")({}, {}), undefined);
  assert.equal(reloaded.get("context")({ messages: history }).messages.at(-1).content, fact);
  assert.equal(await reloaded.get("before_agent_start")({}, {}), undefined);
  assert.equal(reloaded.get("context")({ messages: history }).messages.at(-1).content, fact);
  // Restoring the launch-time value means there is no delta; the previous turn's correction must disappear.
  update = null;
  assert.equal(await reloaded.get("before_agent_start")({}, {}), undefined);
  assert.equal(reloaded.get("context")({ messages: history }), undefined);
  const disabled = processWithCurrentSettings(); // Settings restarts Pi with memory disabled, resuming this same history.
  assert.equal(await disabled.get("before_agent_start")({}, {}), undefined);
  const resumed = disabled.get("context")({ messages: JSON.parse(persisted) })?.messages ?? JSON.parse(persisted);
  assert.doesNotMatch(JSON.stringify(resumed), /DISTINCTIVE_SETTINGS_FACT/);
  assert.match(JSON.stringify(resumed), /Use bullet points/);
});
