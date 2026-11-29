import assert from "node:assert/strict";
import { test } from "node:test";
import { deniedToolPattern } from "../../Sources/Dahlia/PiExtension/worker-tools.ts";

test("a denied pattern matches whole tool names, with * matching anything", () => {
  const patterns = ["bash", "mcp__slack__post_*"];
  assert.equal(deniedToolPattern("bash", patterns), "bash");
  assert.equal(deniedToolPattern("mcp__slack__post_message", patterns), "mcp__slack__post_*");
  assert.equal(deniedToolPattern("mcp__slack__read_history", patterns), undefined);
  assert.equal(deniedToolPattern("bash_extra", patterns), undefined);
  assert.equal(deniedToolPattern("anything", ["*"]), "*");
  // Regular expression characters in a name stay literal.
  assert.equal(deniedToolPattern("mcpXslack", ["mcp.slack"]), undefined);
  assert.equal(deniedToolPattern("read", []), undefined);
});
