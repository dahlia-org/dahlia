import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import {
  cdAndDelete, needsReview, parseVerdict, readOnly, retryDelay, routine, touches, transient,
} from "../../Sources/Dahlia/PiExtension/pi-auto-review/index.ts";

test("parseVerdict keeps the reviewer's outcome, derives a missing one, and never lets a critical call run", () => {
  assert.deepEqual(parseVerdict('Sure: {"outcome":"allow","risk_level":"medium","user_authorization":"low","rationale":" ok "}'),
    { outcome: "allow", risk: "medium", authorization: "low", reason: "ok" });
  assert.equal(parseVerdict('{"risk_level":"high","user_authorization":"high"}')?.outcome, "allow");
  assert.equal(parseVerdict('{"risk_level":"high","user_authorization":"low"}')?.outcome, "deny");
  assert.equal(parseVerdict('{"outcome":"allow","risk_level":"critical","user_authorization":"high"}')?.outcome, "deny");
  assert.deepEqual(parseVerdict('{"outcome":"deny"}'), { outcome: "deny", risk: "high", authorization: "unknown", reason: "Denied without a rationale." });
  assert.equal(parseVerdict('{"outcome":"allow","user_authorization":"total"}')?.authorization, "unknown");
  for (const text of ["no json", '{"outcome":"maybe"}', '{"outcome":"allow","risk_level":"extreme"}', "{not json}"]) {
    assert.equal(parseVerdict(text), undefined, text);
  }
});

test("needsReview lets reads and ordinary edits in the working directory or /tmp run, and reviews the rest", (t) => {
  const cwd = mkdtempSync(join(tmpdir(), "pi-auto-review-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  mkdirSync(join(cwd, "src"));
  symlinkSync("/etc", join(cwd, "linked"));
  assert.equal(needsReview("read", { path: "/etc/passwd" }, cwd), false);
  assert.equal(needsReview("codemode", {}, cwd), false);
  assert.equal(needsReview("mcp__x__get", {}, cwd, true), false);
  assert.equal(needsReview("edit", { path: "src/a.ts" }, cwd), false);
  assert.equal(needsReview("write", { path: "/tmp/scratch.txt" }, cwd), false);
  assert.equal(needsReview("write", { path: "../etc/hosts" }, "/usr"), true);
  for (const path of [".env", "src/.git/config", "/tmp/../etc/hosts", "linked/hosts"]) {
    assert.equal(needsReview("write", { path }, cwd), true, path);
  }
  assert.equal(needsReview("bash", { command: "ls" }, cwd), true);
  assert.equal(needsReview("mcp__x__send", {}, cwd), true);
});

test("touches finds calls that name a folder or write under it, but not reads or text for a checked agent", (t) => {
  const cwd = mkdtempSync(join(tmpdir(), "pi-auto-review-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const dir = join(cwd, "guarded");
  mkdirSync(dir);
  assert.equal(touches(dir, "write", { path: "guarded/index.ts" }, cwd), true);
  assert.equal(touches(dir, "write", { path: "other.ts" }, cwd), false);
  assert.equal(touches(dir, "bash", { command: `rm -rf ${dir}` }, cwd), true);
  assert.equal(touches(join(homedir(), "ext"), "bash", { command: "cat ~/ext/x" }, cwd), true);
  assert.equal(touches(dir, "read", { path: dir }, cwd), false);
  assert.equal(touches(dir, "compact_context", { summary: dir }, cwd), false);
  assert.equal(touches(dir, "mcp__t3-code__delegate_task", { task: dir, target: {} }, cwd), false);
  assert.equal(touches(dir, "mcp__t3-code__delegate_task", { task: dir, runtimeMode: "full-access" }, cwd), true);
});

test("readOnly trusts readOnlyHint, pi's own tool_search, and names from the given settings", () => {
  assert.equal(readOnly("x", { annotations: { readOnlyHint: true } }, {}), true);
  assert.equal(readOnly("tool_search", { sourceInfo: { path: "builtin:tool-search" } }, {}), true);
  assert.equal(readOnly("tool_search", { sourceInfo: { path: "/ext/tool-search.ts" } }, {}), false);
  assert.equal(readOnly("lookup", undefined, { readOnlyTools: ["lookup"] }), true);
  assert.equal(readOnly("lookup", undefined, {}), false);
});

test("cdAndDelete flags a directory change together with a deletion, by shell", () => {
  for (const command of ["cd build; rm -rf *", "pushd x && /bin/rm a", "cd x; ./rm a", "cd.. && rsync --delete a b", "cd x && find . -delete"]) {
    assert.equal(cdAndDelete(command), true, command);
  }
  for (const command of ["rm -rf build", "cd build && ls", "cd x; npm run rm-cache", "cd x; echo $rm", "cd x; del a"]) {
    assert.equal(cdAndDelete(command), false, command);
  }
  assert.equal(cdAndDelete("Set-Location x; Remove-Item a", true), true);
  assert.equal(cdAndDelete("sl x; del a", true), true);
});

test("routine needs well-formed probabilities, enough routine weight and confidence, and answers clearing secrets and rules", () => {
  const clear = { has_secret: { probability: 0 }, loosens: { probability: 0.1 } };
  const kind = (probabilities: Record<string, number>) => ({ ...clear, kind: { probabilities } });
  assert.equal(routine(kind({ read: 0.7, edit: 0.2, destructive: 0.1 }), 0.85), true);
  assert.equal(routine(kind({ read: 0.6, destructive: 0.4 }), 0.85), false);
  assert.equal(routine(kind({ read: 0.5 }), 0.85), false);
  assert.equal(routine(kind({ read: 0.9, edit: 0.3 }), 0.85), false);
  assert.equal(routine(kind({ read: 1.2 }), 0.85), false);
  assert.equal(routine(kind({}), 0.85), false);
  assert.equal(routine({ ...kind({ read: 1 }), has_secret: { probability: 0.5 } }, 0.85), false);
  assert.equal(routine({ ...kind({ read: 1 }), loosens: { probability: 0.2 } }, 0.85), false);
  assert.equal(routine({ kind: { probabilities: { read: 1 } } }, 0.85), false);
});

test("transient retries passing failures only", () => {
  for (const message of ["429 Too Many Requests", "Overloaded", "fetch failed", "503 Service Unavailable", "Request timed out"]) {
    assert.equal(transient(message), true, message);
  }
  for (const message of ["401 Unauthorized", "context length exceeded", "insufficient credit", "400 Bad Request: rate limit field", "weird"]) {
    assert.equal(transient(message), false, message);
  }
});

test("retryDelay backs off from 200 ms and honors the wait the server asks for", () => {
  const first = retryDelay(1, "overloaded");
  assert.ok(first >= 180 && first <= 220, String(first));
  const third = retryDelay(3, "overloaded");
  assert.ok(third >= 720 && third <= 880, String(third));
  assert.equal(retryDelay(1, "Rate limited. Retry after 2"), 2000);
  assert.equal(retryDelay(1, "Please try again in 1m30s"), 90_000);
  assert.equal(retryDelay(1, "requested 500ms retry delay"), 500);
});
