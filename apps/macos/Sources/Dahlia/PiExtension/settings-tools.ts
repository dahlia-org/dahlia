// Dahlia's settings tools. Dahlia owns the catalog, validation, and every write; the model only names settings and values.
const scope = { type: "string", enum: ["app", "workspace", "agent", "providerAccount"] };
const agent = { type: "string", description: "For an agent's settings: the agent's name or ID." };

export const settingsToolSchemas = [
  {
    name: "settings_search",
    description: "Find Dahlia's settings and read their current values. Returns each setting's ID, what it does, its "
      + "options, current and default value, whether you may change it (and why not), when a change applies, and where "
      + "it is in Settings. Secrets show only whether they are set. Call this before answering a question about a "
      + "setting or changing one. An empty query lists every catalog setting. MCP configuration/availability, "
      + "provider sign-in status, and Omnigent are outside this catalog.",
    parameters: {
      type: "object",
      properties: {
        query: { type: "string", description: "Words to match, such as 'dark mode' or 'summary language'." },
        scope,
        agent,
      },
      additionalProperties: false,
    },
  },
  {
    name: "settings_set",
    description: "Change settings the user asked you to change. Only settings that settings_search marks changeable "
      + "are accepted; for the others, explain why and use settings_open. Never change a setting the user did not ask "
      + "for; you may suggest one. The change follows this chat's approval mode, like a tool that writes. The result "
      + "gives each setting's value before and after, including unchanged model companions, and when it applies; "
      + "tell the user. To undo, send all applied results together, including unchanged companions: set each before "
      + "value and pass its after value as expected, so a later change by the user is not undone.",
    parameters: {
      type: "object",
      properties: {
        changes: {
          type: "array",
          minItems: 1,
          items: {
            type: "object",
            properties: {
              id: { type: "string", description: "The setting ID from settings_search." },
              value: { description: "The new value, of the setting's type." },
              workspace: { type: "string", description: "For Workspace settings, required: the workspace ID from settings_search. Reuse the returned ID when undoing." },
              expected: { description: "Optional. The value you expect it to have now; nothing changes if it differs." },
              agent,
            },
            required: ["id", "value"],
            additionalProperties: false,
          },
        },
        reason: { type: "string", description: "One line on what the user asked for." },
      },
      required: ["changes"],
      additionalProperties: false,
    },
  },
  {
    name: "settings_open",
    description: "Open the place in Dahlia where the user changes a setting: its Settings page, or the agent's panel "
      + "for an agent's settings. Use it for settings you may not change, sign-ins, secrets, and macOS permissions.",
    parameters: {
      type: "object",
      properties: { id: { type: "string", description: "The setting ID from settings_search." }, agent },
      required: ["id"],
      additionalProperties: false,
    },
  },
];
export const settingsTools = settingsToolSchemas.map((schema) => schema.name);

const text = (result: unknown) => ({ content: [{ type: "text", text: JSON.stringify(result) }] });

// `approve` is the chat's approval path (dahlia.ts): undefined to go ahead, or `{ block, reason }`.
export function registerSettingsTools(pi: any, bridge: any, approve: any) {
  for (const schema of settingsToolSchemas) {
    pi.registerTool({
      ...schema,
      label: schema.name,
      execute: async (toolCallId: string, args: any, signal: AbortSignal, _update: unknown, ctx: any) => {
        if (signal.aborted) return text({ error: "This tool call was cancelled." });
        if (schema.name !== "settings_set") return text(await bridge(ctx, schema.name, args ?? {}));
        // Dahlia checks every change and reads the values before asking, then writes only what is still unchanged.
        const prepared = await bridge(ctx, "settings_prepare", args ?? {});
        if (!prepared?.request_id) return text(prepared);
        const blocked = signal.aborted
          ? { block: true, reason: "This tool call was cancelled." }
          : await approve({ ...ctx, signal }, "settings_set", prepared.approval, toolCallId);
        const approved = !blocked && !signal.aborted && !ctx.signal?.aborted;
        const result = await bridge(ctx, "settings_commit", { request_id: prepared.request_id, approved });
        return text(blocked ? { ...result, reason: blocked.reason } : result);
      },
    });
  }
}
