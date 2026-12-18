import assert from "node:assert/strict";
import { test } from "node:test";
import { registerLearningTools, registerContextUpdates } from "../../Sources/Dahlia/PiExtension/learning-tools.ts";

test("an agent gets its own memory schema and other chats keep Hermes's, told when memory reaches them", () => {
  const previous = process.env.DAHLIA_PI_PROFILE;
  const memoryFor = (profile: string | undefined) => {
    if (profile === undefined) delete process.env.DAHLIA_PI_PROFILE;
    else process.env.DAHLIA_PI_PROFILE = profile;
    const registered: any[] = [];
    registerLearningTools({ registerTool: (entry: any) => registered.push(entry), getAllTools: () => [] }, async () => ({}));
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

test("agent language changes the system prompt without adding a SOUL message", async () => {
  const handlers = new Map<string, any>();
  let update: any;
  registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => update);
  const newTurn = () => ({ systemPromptOptions: { sections: { skills: "Existing skills" } } });
  const start = handlers.get("before_agent_start");

  update = { languageRule: "Write in English." };
  const english = newTurn();
  assert.equal(await start(english, {}), undefined);
  assert.deepEqual(english.systemPromptOptions.sections, { skills: "Existing skills", dahlia_reply_language: "Write in English." });

  update = { languageRule: "Reply in the user's language.", soul: "Use bullet points." };
  const auto = newTurn();
  const result = await start(auto, {});
  assert.deepEqual(auto.systemPromptOptions.sections, { skills: "Existing skills", dahlia_reply_language: "Reply in the user's language." });
  assert.equal(result.message.content, "Use bullet points.");

  update = null;
  const noLanguage = newTurn();
  assert.equal(await start(noLanguage, {}), undefined);
  assert.deepEqual(noLanguage.systemPromptOptions.sections, { skills: "Existing skills" });
});

test("bot tools stay blocked until a regular turn authorizes them", async () => {
  const handlers = new Map();
  let update: any = { textOnly: true };
  const textOnly = registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => update);
  const start = handlers.get("before_agent_start");
  await start({}, {});
  assert.equal(textOnly(), true);
  update = { textOnly: false };
  await start({}, {});
  assert.equal(textOnly(), false);
  update = null;
  await start({}, {});
  assert.equal(textOnly(), true);
});
