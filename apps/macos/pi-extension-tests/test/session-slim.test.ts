import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { archive, isArchived } from "../../Sources/Dahlia/PiExtension/pi-session-slim/index.js";
import { registerSessionSlim, setSessionCwd } from "../../Sources/Dahlia/PiExtension/session-slim.ts";

test("a restored archived session runs in Pi's working directory with one header", async () => {
  const dir = mkdtempSync(join(tmpdir(), "dahlia-session-slim-"));
  try {
    const file = join(dir, "2026-01-01T00-00-00-000Z_thread.jsonl");
    const lines = [{ type: "session", version: 3, id: "thread", timestamp: "2026-01-01T00:00:00.000Z", cwd: "/old" }];
    for (let i = 0; i < 40; i++) {
      lines.push({ type: "message", id: `m${i}`, parentId: i ? `m${i - 1}` : null, message: { role: i % 2 ? "assistant" : "user", content: [{ type: "text", text: "x".repeat(2000) }] } });
    }
    writeFileSync(file, lines.map((l) => JSON.stringify(l)).join("\n") + "\n");
    await archive(file);
    assert.ok(isArchived(file));
    const stub = readFileSync(file, "utf8");
    const end = stub.indexOf("\n");
    // Swift's JSONEncoder may also change header key order when updating cwd.
    const header = Object.fromEntries(Object.entries(JSON.parse(stub.slice(0, end))).reverse());
    writeFileSync(file, JSON.stringify(header) + stub.slice(end));
    // Dahlia must replace even a deleted cwd before Pi validates the stub at startup.
    setSessionCwd(file, process.cwd());

    const handlers: Record<string, ((event: any, ctx: any) => any)[]> = {};
    registerSessionSlim({ on: (name: string, handler: any) => (handlers[name] ??= []).push(handler), registerCommand() {} });
    const ctx = { ui: { notify() {} } };
    for (const handler of handlers.session_before_switch) assert.equal((await handler({ targetSessionFile: file }, ctx))?.cancel, undefined);

    const restored = readFileSync(file, "utf8").trim().split("\n").map((l) => JSON.parse(l));
    assert.ok(!isArchived(file));
    assert.equal(restored.length, lines.length);
    assert.equal(restored.filter((e) => e.type === "session").length, 1);
    assert.equal(restored[0].cwd, process.cwd());
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
