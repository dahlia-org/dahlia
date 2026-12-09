import assert from "node:assert/strict";
import { test } from "node:test";
import { createApprovalHandler } from "../../Sources/Dahlia/PiExtension/approval-bridge.ts";

test("native preflight gates even full access and a denial never asks for approval", async () => {
  const calls: string[] = [];
  const { approve } = createApprovalHandler({ on() {} }, async (_ctx, method) => {
    calls.push(method);
    return method === "approvalCheck" ? false : "fullAccess";
  });
  assert.deepEqual(await approve({}, "write", {}), { block: true, reason: "This tool call cannot be approved." });
  assert.deepEqual(calls, ["approvalCheck"]);
});

test("each call reads the current mode and honors the user's decision", async () => {
  const calls: string[] = [];
  let mode = "fullAccess";
  let decision = "cancel";
  const { approve } = createApprovalHandler({ on() {} }, async (_ctx, method) => {
    calls.push(method);
    if (method === "approvalCheck") return true;
    return method === "approvalMode" ? mode : decision;
  });
  assert.equal(await approve({}, "write", {}), undefined);
  mode = "ask";
  assert.equal((await approve({}, "write", {}))?.block, true);
  decision = "accept";
  assert.equal(await approve({}, "write", {}), undefined);
  assert.deepEqual(calls, ["approvalCheck", "approvalMode", "approvalCheck", "approvalMode", "approval", "approvalCheck", "approvalMode", "approval"]);
});
