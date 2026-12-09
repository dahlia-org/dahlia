import { reviewDenial, reviewMCP } from "./mcp-review.ts";

type Bridge = (ctx: any, method: string, payload: unknown) => Promise<any>;

// Each chat process owns its denial state; native preflight remains the authority for every call.
export function createApprovalHandler(pi: any, bridge: Bridge) {
  let blockedThisRun = false;
  pi.on("agent_start", () => { blockedThisRun = false; });
  const block = (reason: string) => {
    blockedThisRun = true;
    return { block: true, reason };
  };
  const approve = async (ctx: any, name: string, payload: any, toolCallId?: string) => {
    // Use the same native bounds and registered-server checks for AI, manual and Full access decisions.
    if (await bridge(ctx, "approvalCheck", payload) !== true) return block("This tool call cannot be approved.");
    // Dahlia owns the approval mode; asking per call applies a change made during the turn to the next tool.
    const approvalMode = await bridge(ctx, "approvalMode", {});
    if (approvalMode === "fullAccess") return;
    let reason: string | undefined = payload.reason;
    if (approvalMode === "autoReview") {
      const model = await bridge(ctx, "reviewModel", {});
      // Only the reviewer sees earlier denials; a classifier cannot approve a workaround in this run.
      const triage = blockedThisRun ? null : await bridge(ctx, "reviewTriage", {});
      const verdict = await reviewMCP(ctx, name, payload.arguments, model, triage, toolCallId);
      if (ctx.signal?.aborted) return block("MCP AI review was cancelled.");
      if (verdict.risk !== "unknown") return verdict.outcome === "allow" ? undefined : block(reviewDenial(verdict));
      reason = `MCP AI review failed: ${verdict.reason}`;
    }
    const decision = await bridge(ctx, "approval", { ...payload, reason });
    if (decision !== "accept") return block("The user declined this tool call.");
    return;
  };
  return { block, approve };
}
