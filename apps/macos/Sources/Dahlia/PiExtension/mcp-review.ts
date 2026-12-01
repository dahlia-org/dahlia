// Ambient context and other agents' requests cannot confer direct user authorization for MCP mutations.
export function reviewBranch(branch: any[]): any[] {
  return branch.flatMap((entry) => {
    if (entry.type !== "message" || entry.message.role !== "user") return [entry];
    const content = entry.message.content;
    let text = typeof content === "string" ? content : content.filter((part: any) => part.type === "text").map((part: any) => part.text).join("\n");
    const ambient: string[] = [];
    text = text.replace(/^<context>\n[\s\S]*?<\/context>\s*/, (block: string) => { ambient.push(block); return ""; });
    text = text.replace(/<thread_request source="dahlia" untrusted="true">[\s\S]*?<\/thread_request>/g, (block: string) => { ambient.push(block); return ""; });
    text = text.replace(/<thread_results source="dahlia" untrusted="true">[\s\S]*?<\/thread_results>/g, (block: string) => { ambient.push(block); return ""; });
    text = text.replace(/<live_transcript(?: source="dahlia")?>[\s\S]*?<\/live_transcript>/g, (block: string) => { ambient.push(block); return ""; });
    const entries = ambient.length === 0 ? [] : [{
      ...entry,
      message: { role: "toolResult", toolName: "dahlia_context", content: [{ type: "text", text: ambient.join("\n") }] },
    }];
    return [...entries, { ...entry, message: { ...entry.message, content: text } }];
  });
}

// In Auto review a denied call goes back to the model, as in Codex; only a failed review (risk unknown) asks the user.
export function reviewDenial(verdict: { risk: string; reason: string }, toolName = ""): string {
  const recovery = toolName === "schedule"
    ? "Tell the user why, and that they can change this chat's approval method to Always ask or Skip all approvals and ask again."
    : "Tell the user why, and that they can do it themselves or change this chat's approval method to Always ask or Skip all approvals and ask again.";
  return `AI review did not allow this action (${verdict.risk} risk): ${verdict.reason} Do not retry it or work around it. `
    + recovery;
}

type TriageConfiguration = { model: string; endpoint: string; provider: string };

export function reviewerEffort(model: any): "low" | "high" {
  const { input, output } = model?.cost ?? {};
  // Pi prices are USD per million tokens. Zero often means unknown (for example, subscriptions).
  if ([input, output].every((price) => Number.isFinite(price) && price > 0)) {
    return input >= 2 || output >= 10 ? "low" : "high";
  }
  return "high";
}

// `toolCallId` puts the review in the trace of that tool call: its model calls and its verdict.
export async function reviewMCP(ctx: any, toolName: string, input: unknown, model = "", configuration?: TriageConfiguration | null, toolCallId = "") {
  const context = { ...ctx, sessionManager: { getBranch: () => reviewBranch(ctx.sessionManager.getBranch()) } };
  let verdict: any;
  try {
    // The bundled pi-auto-review; Dahlia imports only `review`, and Pi never loads its extension.
    const { review, configured } = await import(process.env.DAHLIA_PI_AUTO_REVIEW ?? "");
    // Earlier versions ignore options.settings; never review with a model or classifier the host did not choose.
    if (typeof configured !== "function") throw new Error("The bundled pi-auto-review does not support host settings.");
    let triage: Record<string, unknown> | undefined;
    if (configuration?.model === "system.ai.openjev-qwen35-4b") {
      try {
        const apiKey = await ctx.modelRegistry.getApiKeyForProvider(configuration.provider);
        // Upstream's default threshold for OpenJev is 0.85.
        if (apiKey) triage = { enabled: true, model: configuration.model, endpoint: configuration.endpoint, apiKey, tools: [toolName] };
      } catch {
        // Missing or expired classifier credentials leave this action to the reviewer.
      }
    }
    // A model enabled in Settings after this chat started is not in Pi's in-memory catalogue yet.
    let selected = ctx.model;
    if (model) {
      const slash = model.indexOf("/");
      selected = ctx.modelRegistry.find(model.slice(0, slash), model.slice(slash + 1));
      if (!selected) {
        await ctx.modelRegistry.refresh();
        selected = ctx.modelRegistry.find(model.slice(0, slash), model.slice(slash + 1));
      }
    }
    // Dahlia owns these settings: null keeps PI_AUTO_REVIEW_MODEL and the account's autoReview from choosing the
    // reviewer or turning on a different classifier or threshold.
    verdict = await review(context, toolName, input, {
      settings: { model: model || null, effort: reviewerEffort(selected), triage: triage ?? null },
    });
  } catch {
    verdict = { outcome: "deny", risk: "unknown", reason: "MCP AI review failed." };
  }
  const exporter = toolCallId ? (globalThis as any)[Symbol.for("pi-otel-exporter")] : undefined;
  if (exporter) {
    for (const call of verdict.trace?.calls ?? []) {
      exporter.inference?.(toolCallId, {
        operation: call.operation, model: call.request.model,
        // pi-auto-review knows the classifier by its model alone.
        provider: call.request.provider ?? configuration?.provider,
        start: call.startTime, end: call.endTime, usage: call.usage, answers: call.response?.answers,
        stopReason: call.error ? (call.error.type === "aborted" ? "aborted" : "error") : call.response?.stopReason ?? "stop",
      });
    }
    exporter.evaluation?.(toolCallId, { name: "auto_review", label: verdict.risk === "unknown" ? "failed" : verdict.outcome,
      ...(verdict.risk === "unknown" ? {} : { explanation: verdict.reason }) });
  }
  return verdict;
}
