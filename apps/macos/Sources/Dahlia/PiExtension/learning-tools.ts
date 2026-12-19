export const learningTools = ["skills_list", "skill_view", "skill_manage", "skill_optimize"];

// App context must follow command/template expansion rather than changing their raw input.
export function registerContextUpdates(pi: any, bridge: any) {
  // Request context for this turn only. Swift supplies the current file again after a reload.
  let textOnly = true;
  let memory: string | undefined;
  pi.on("before_agent_start", async (event: any, ctx: any) => {
    textOnly = true;
    const update = await bridge(ctx, "context_update", {});
    textOnly = update?.textOnly !== false;
    memory = typeof update?.memory === "string" && update.memory ? update.memory : undefined;
    if (typeof update?.languageRule === "string" && update.languageRule) {
      event.systemPromptOptions.sections.dahlia_reply_language = update.languageRule;
    }
    if (typeof update?.soul === "string" && update.soul) {
      return { message: { customType: "dahlia-soul-update", content: update.soul, display: false } };
    }
  });
  pi.on("context", (event: any) => {
    const messages = withoutMemoryPayloads(event.messages);
    if (memory) return { messages: [...messages, {
      role: "custom", customType: "dahlia-memory-update", content: memory, display: false, timestamp: Date.now(),
    }] };
    if (messages !== event.messages) return { messages };
  });
  // Pi summarizes session entries directly, bypassing the normal context hook.
  pi.on("session_before_compact", ({ preparation }: any) => {
    preparation.messagesToSummarize = withoutMemoryPayloads(preparation.messagesToSummarize);
    preparation.turnPrefixMessages = withoutMemoryPayloads(preparation.turnPrefixMessages);
  });
  return () => textOnly;
}

function withoutMemoryPayloads(messages: any[]) {
  const filtered = messages.map(withoutMemoryPayload);
  return filtered.some((message, i) => message !== messages[i]) ? filtered : messages;
}

// Both a call and its validation error may contain the complete file.
export function withoutMemoryPayload(message: any) {
  if (message.role === "toolResult" && message.toolName === "memory") {
    const text = message.isError ? "Memory update failed." : "Memory tool finished.";
    return { ...message, details: undefined, content: [{ type: "text", text }] };
  }
  const isMemory = (block: any) => block.type === "toolCall" && block.name === "memory";
  if (message.role !== "assistant" || !Array.isArray(message.content) || !message.content.some(isMemory)) return message;
  const content = message.content.map((block: any) => isMemory(block)
    ? { type: block.type, id: block.id, name: block.name, arguments: {} }
    : block);
  return { ...message, content };
}
