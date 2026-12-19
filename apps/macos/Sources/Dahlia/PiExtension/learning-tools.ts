export const learningTools = ["skills_list", "skill_view", "skill_manage", "skill_optimize"];

// App context must follow command/template expansion rather than changing their raw input.
export function registerContextUpdates(pi: any, bridge: any) {
  // Availability and language are turn-scoped; AGENTS.md directs the agent to read its files.
  let textOnly = true;
  let memoryEnabled = false;
  pi.on("before_agent_start", async (event: any, ctx: any) => {
    textOnly = true;
    memoryEnabled = false;
    const update = await bridge(ctx, "context_update", {});
    textOnly = update?.textOnly !== false;
    memoryEnabled = update?.memoryEnabled === true;
    if (typeof update?.memoryEnabled === "boolean") {
      event.systemPromptOptions.sections.dahlia_agent_memory = memoryEnabled
        ? "Read current guidance and memory as directed by AGENTS.md."
        : "Memory is disabled for this turn. Do not read or change MEMORY.md or memory/. Read SOUL.md as directed by AGENTS.md.";
    }
    if (typeof update?.languageRule === "string" && update.languageRule) {
      event.systemPromptOptions.sections.dahlia_reply_language = update.languageRule;
    }
  });
  pi.on("context", (event: any) => {
    const messages = withoutMemoryPayloads(event.messages, !memoryEnabled);
    if (messages !== event.messages) return { messages };
  });
  // Pi summarizes session entries directly, bypassing the normal context hook.
  pi.on("session_before_compact", ({ preparation }: any) => {
    const count = preparation.messagesToSummarize.length;
    const messages = withoutMemoryPayloads([...preparation.messagesToSummarize, ...preparation.turnPrefixMessages], true);
    preparation.messagesToSummarize = messages.slice(0, count);
    preparation.turnPrefixMessages = messages.slice(count);
  });
  return Object.assign(() => textOnly, { memoryEnabled: () => memoryEnabled });
}

export function withoutMemoryPayloads(messages: any[], stripPrivateFiles = true) {
  const results = messages.filter((message) => message.role === "toolResult");
  const completed = new Set(results.map((message) => message.toolCallId));
  // Pending writes may already contain memory, before resolved file access supplies provenance.
  const pendingWrites = messages.flatMap((message) => message.role === "assistant" && Array.isArray(message.content) ? message.content : [])
    .filter((block) => block.type === "toolCall" && ["write", "edit"].includes(block.name) && !completed.has(block.id))
    .map((block) => block.id);
  const privateCalls = new Set(stripPrivateFiles ? [
    ...results.filter((message) => message.details?.dahliaPrivateMemory === true).map((message) => message.toolCallId),
    ...pendingWrites,
  ] : []);
  const filtered = messages.map((message) => withoutMemoryPayload(message, privateCalls));
  return filtered.some((message, i) => message !== messages[i]) ? filtered : messages;
}

// Both a call and its validation error may contain the complete file.
function withoutMemoryPayload(message: any, privateCalls = new Set<string>()) {
  if (message.role === "toolResult" && (message.toolName === "memory" || privateCalls.has(message.toolCallId))) {
    const text = message.isError ? "Memory update failed." : "Memory tool finished.";
    return { ...message, details: undefined, content: [{ type: "text", text }] };
  }
  const isMemory = (block: any) => block.type === "toolCall" && (block.name === "memory" || privateCalls.has(block.id));
  if (message.role !== "assistant" || !Array.isArray(message.content) || !message.content.some(isMemory)) return message;
  const content = message.content.map((block: any) => isMemory(block)
    ? { type: block.type, id: block.id, name: block.name, arguments: {} }
    : block);
  return { ...message, content };
}
