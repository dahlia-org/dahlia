import assert from "node:assert/strict";
import { test } from "node:test";
import { learningTools, registerContextUpdates } from "../../Sources/Dahlia/PiExtension/learning-tools.ts";

test("learning tools expose only skill operations", () => {
  assert.deepEqual(learningTools, ["skills_list", "skill_view", "skill_manage", "skill_optimize"]);
});

test("context updates change availability and language without injecting file contents", async () => {
  const handlers = new Map<string, any>();
  let update: any = { textOnly: true, memoryEnabled: true, languageRule: "Write in English.", memory: "PRIVATE_MEMORY", soul: "PRIVATE_SOUL" };
  const state = registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => update);
  const turn = () => ({ prompt: "expanded command arguments", systemPromptOptions: { sections: {} as Record<string, string> } });
  const first = turn();
  assert.equal(await handlers.get("before_agent_start")(first, {}), undefined);
  assert.equal(first.prompt, "expanded command arguments");
  assert.equal(state(), true);
  assert.equal(state.memoryEnabled(), true);
  assert.equal(first.systemPromptOptions.sections.dahlia_reply_language, "Write in English.");
  assert.match(first.systemPromptOptions.sections.dahlia_agent_memory, /AGENTS.md/);
  assert.doesNotMatch(JSON.stringify(first), /PRIVATE_MEMORY|PRIVATE_SOUL/);
  assert.equal(handlers.get("context")({ messages: [] }), undefined);
  update = { textOnly: false, memoryEnabled: false };
  const next = turn();
  await handlers.get("before_agent_start")(next, {});
  assert.equal(state(), false);
  assert.equal(state.memoryEnabled(), false);
  assert.match(next.systemPromptOptions.sections.dahlia_agent_memory, /Memory is disabled/);
  update = null;
  await handlers.get("before_agent_start")(turn(), {});
  assert.equal(state(), true);
  assert.equal(state.memoryEnabled(), false);
});

test("resuming with memory off strips file snapshots while preserving other calls", async () => {
  const handlers = new Map<string, any>();
  registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => ({}));
  await handlers.get("before_agent_start")({}, {});
  const memory = { type: "toolCall", id: "a", name: "memory", arguments: { expected: "old", text: "new" } };
  const read = { type: "toolCall", id: "b", name: "read", arguments: { path: "file" } };
  const failure = { role: "toolResult", toolName: "memory", isError: true, content: "Received arguments: private" };
  const legacy = { ...failure, isError: false, content: "private entries", details: "private" };
  const history = [{ role: "assistant", content: [memory, read] }, failure, legacy];
  const preparation = { messagesToSummarize: history, turnPrefixMessages: history };
  handlers.get("session_before_compact")({ preparation });
  assert.doesNotMatch(JSON.stringify(preparation), /private|expected/);
  assert.equal(failure.content, "Received arguments: private");
  const result = handlers.get("context")({ messages: history });
  assert.deepEqual(result.messages[0].content, [{ ...memory, arguments: {} }, read]);
  assert.deepEqual(preparation.messagesToSummarize, result.messages);
  assert.deepEqual(preparation.turnPrefixMessages, result.messages);
  assert.equal(memory.arguments.text, "new");
});


test("private file history is available to the owner and removed when disabled or compacting", async () => {
  const handlers = new Map<string, any>();
  let memoryEnabled = true;
  registerContextUpdates({ on: (name: string, handler: any) => handlers.set(name, handler) }, async () => ({ memoryEnabled }));
  await handlers.get("before_agent_start")({ systemPromptOptions: { sections: {} } }, {});
  const history = [
    { role: "assistant", content: [{ type: "toolCall", id: "private", name: "edit", arguments: { oldText: "SECRET" } }] },
    { role: "toolResult", toolCallId: "private", toolName: "edit", isError: true, details: { dahliaPrivateMemory: true }, content: [{ type: "text", text: "SECRET" }] },
    { role: "toolResult", toolCallId: "work", toolName: "read", content: [{ type: "text", text: "draft" }] },
  ];
  assert.equal(handlers.get("context")({ messages: history }), undefined);
  const preparation = { messagesToSummarize: history, turnPrefixMessages: history };
  handlers.get("session_before_compact")({ preparation });
  assert.doesNotMatch(JSON.stringify(preparation), /SECRET/);
  assert.match(JSON.stringify(preparation), /draft/);
  const split = { messagesToSummarize: history.slice(0, 1), turnPrefixMessages: history.slice(1) };
  handlers.get("session_before_compact")({ preparation: split });
  assert.doesNotMatch(JSON.stringify(split), /SECRET/);
  memoryEnabled = false;
  await handlers.get("before_agent_start")({ systemPromptOptions: { sections: {} } }, {});
  const result = handlers.get("context")({ messages: history });
  assert.doesNotMatch(JSON.stringify(result), /SECRET/);
  assert.match(JSON.stringify(history), /SECRET/);
});
