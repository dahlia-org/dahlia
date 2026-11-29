import assert from "node:assert/strict";
import fs, { appendFileSync, existsSync, mkdtempSync, readFileSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import sessionSlim, { archive, isArchived, restore } from "../../Sources/Dahlia/PiExtension/pi-session-slim/index.js";
import zlib, { crc32, deflateSync } from "node:zlib";
import { syncBuiltinESMExports } from "node:module";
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

function fixture(dir: string) {
  const file = join(dir, "session_thread.jsonl");
  const text = JSON.stringify({ type: "session", version: 3, id: "thread", cwd: process.cwd() }) + "\n"
    + JSON.stringify({ type: "message", id: "m", message: { role: "user", content: "x".repeat(100_000) } }) + "\n";
  writeFileSync(file, text);
  return { file, text };
}

test("restore keeps a concurrent append and its archive, then retries without losing the turn", async () => {
  const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-append-"));
  const descriptor = Object.getOwnPropertyDescriptor(fs, "createReadStream")!;
  try {
    const { file, text } = fixture(dir);
    await archive(file);
    const stub = readFileSync(file, "utf8");
    const extra = JSON.stringify({ type: "message", id: "new-turn", message: { role: "user", content: "next turn" } }) + "\n";
    let injected = false;
    Object.defineProperty(fs, "createReadStream", { ...descriptor, value: (path: any, ...args: any[]) => {
      if (!injected && String(path).startsWith(file + ".") && String(path).endsWith(".tmp")) {
        appendFileSync(file, extra);
        injected = true;
      }
      return descriptor.value(path, ...args);
    } });
    syncBuiltinESMExports();
    await assert.rejects(restore(file), /changed while restoring/);
    assert.ok(injected && isArchived(file));
    assert.equal(readFileSync(file, "utf8"), stub + extra);
    Object.defineProperty(fs, "createReadStream", descriptor);
    syncBuiltinESMExports();
    await restore(file);
    assert.equal(readFileSync(file, "utf8"), text + extra);
    assert.ok(!isArchived(file));
  } finally {
    Object.defineProperty(fs, "createReadStream", descriptor);
    syncBuiltinESMExports();
    rmSync(dir, { recursive: true, force: true });
  }
});

for (const outcome of ["success", "corrupt", "cancelled", "timeout"] as const) {
  test(`startup restoration ${outcome} reports readiness and gates input`, async (t) => {
    const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-startup-"));
    const saved = process.env.PI_SESSION_SLIM_DAYS;
    process.env.PI_SESSION_SLIM_DAYS = "0";
    try {
      const { file } = fixture(dir);
      await archive(file);
      if (outcome === "corrupt") writeFileSync(file + ".zst", "corrupt archive");
      const stub = readFileSync(file);
      const compressed = readFileSync(file + ".zst");
      const handlers: Record<string, any[]> = {};
      let command: any;
      const readiness: boolean[] = [];
      const ctx = {
        sessionManager: { getSessionFile: () => file, getSessionDir: () => dir },
        ui: { notify() {} },
        switchSession: async () => {
          if (outcome === "cancelled") return { cancelled: true };
          for (const handler of handlers.session_before_switch) {
            if ((await handler({ targetSessionFile: file }, ctx))?.cancel) return { cancelled: true };
          }
          return { cancelled: false };
        },
      };
      sessionSlim({
        on: (name: string, handler: any) => (handlers[name] ??= []).push(handler),
        registerCommand: (_name: string, value: any) => { command = value; },
        sendUserMessage: () => { if (outcome !== "timeout") queueMicrotask(() => { void command.handler("reload", ctx); }); },
      } as any, { ready: async (success) => { readiness.push(success); }, reloadTimeout: outcome === "timeout" ? 10 : undefined });
      if (outcome === "timeout") t.mock.timers.enable({ apis: ["setTimeout"] });
      const startup = handlers.session_start[0]({ reason: "startup" }, ctx);
      if (outcome === "timeout") t.mock.timers.tick(10);
      await startup;
      assert.deepEqual(readiness, [outcome === "success"]);
      assert.equal(handlers.input[0]({ text: "continue" })?.action, outcome === "success" ? undefined : "handled");
      if (outcome !== "success") {
        assert.deepEqual(readFileSync(file), stub);
        assert.deepEqual(readFileSync(file + ".zst"), compressed);
      }
    } finally {
      if (saved === undefined) delete process.env.PI_SESSION_SLIM_DAYS;
      else process.env.PI_SESSION_SLIM_DAYS = saved;
      rmSync(dir, { recursive: true, force: true });
    }
  });
}

for (const corrupt of [false, true]) {
  test(`RPC startup defers restoration and uses the switched context (corrupt=${corrupt})`, async () => {
    const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-rpc-"));
    const saved = process.env.PI_SESSION_SLIM_DAYS;
    process.env.PI_SESSION_SLIM_DAYS = "0";
    try {
      const { file } = fixture(dir);
      await archive(file);
      if (corrupt) writeFileSync(file + ".zst", "corrupt");
      const handlers: Record<string, any[]> = {};
      let command: any;
      const reports: any[] = [];
      const next = { identity: "new context" };
      const ctx = {
        sessionManager: { getSessionFile: () => file, getSessionDir: () => dir },
        ui: { notify() {} },
        switchSession: async (_file: string, options: any) => {
          for (const handler of handlers.session_before_switch) {
            if ((await handler({ targetSessionFile: file }, ctx))?.cancel) return { cancelled: true };
          }
          await options.withSession(next);
          return { cancelled: false };
        },
      };
      sessionSlim({
        on: (name: string, handler: any) => (handlers[name] ??= []).push(handler),
        registerCommand: (_name: string, value: any) => { command = value; },
        sendUserMessage: () => { throw new Error("RPC reload must come from host"); },
      } as any, { deferStartupReload: true, ready: async (success, context) => { reports.push({ success, context }); } });
      await handlers.session_start[0]({ reason: "startup" }, ctx);
      assert.equal(handlers.input[0]({})?.action, "handled");
      assert.deepEqual(reports, []);
      await command.handler("reload", ctx);
      assert.equal(reports.length, 1);
      assert.equal(reports[0].success, !corrupt);
      assert.equal(reports[0].context, corrupt ? ctx : next);
      assert.equal(handlers.input[0]({})?.action, corrupt ? "handled" : undefined);
    } finally {
      if (saved === undefined) delete process.env.PI_SESSION_SLIM_DAYS;
      else process.env.PI_SESSION_SLIM_DAYS = saved;
      rmSync(dir, { recursive: true, force: true });
    }
  });
}

for (const archived of [false, true]) {
  test(`a runtime without zstd acknowledges only plain history (archived=${archived})`, async () => {
    const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-no-zstd-"));
    const saved = { compress: Object.getOwnPropertyDescriptor(zlib, "createZstdCompress")!, decompress: Object.getOwnPropertyDescriptor(zlib, "createZstdDecompress")!, days: process.env.PI_SESSION_SLIM_DAYS };
    process.env.PI_SESSION_SLIM_DAYS = "0";
    try {
      const { file } = fixture(dir);
      if (archived) await archive(file);
      Object.defineProperty(zlib, "createZstdCompress", { value: undefined });
      Object.defineProperty(zlib, "createZstdDecompress", { value: undefined });
      syncBuiltinESMExports();
      const handlers: Record<string, any[]> = {};
      const readiness: boolean[] = [];
      let command: any;
      const ctx = {
        sessionManager: { getSessionFile: () => file, getSessionDir: () => dir },
        ui: { notify() {} },
        switchSession: async (_file: string, options: any) => {
          for (const handler of handlers.session_before_switch) {
            if ((await handler({ targetSessionFile: file }, ctx))?.cancel) return { cancelled: true };
          }
          await options.withSession(ctx);
          return { cancelled: false };
        },
      };
      sessionSlim({
        on: (name: string, handler: any) => (handlers[name] ??= []).push(handler),
        registerCommand: (_name: string, value: any) => { command = value; },
      } as any, { deferStartupReload: true, ready: async (success) => { readiness.push(success); } });
      for (const hook of handlers.session_start) await hook({ reason: "startup" }, ctx);
      await command.handler("reload", ctx);
      assert.deepEqual(readiness, [!archived]);
      assert.equal(handlers.input[0]({})?.action, archived ? "handled" : undefined);
      assert.equal(handlers.tool_result, undefined);
      assert.equal(isArchived(file), archived);
    } finally {
      Object.defineProperty(zlib, "createZstdCompress", saved.compress);
      Object.defineProperty(zlib, "createZstdDecompress", saved.decompress);
      syncBuiltinESMExports();
      if (saved.days === undefined) delete process.env.PI_SESSION_SLIM_DAYS;
      else process.env.PI_SESSION_SLIM_DAYS = saved.days;
      rmSync(dir, { recursive: true, force: true });
    }
  });
}

test("RPC reload schedules automatic archiving in its resumed extension", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-schedule-"));
  const saved = { days: process.env.PI_SESSION_SLIM_DAYS, agent: process.env.PI_CODING_AGENT_DIR };
  process.env.PI_SESSION_SLIM_DAYS = "1";
  process.env.PI_CODING_AGENT_DIR = dir;
  t.mock.timers.enable({ apis: ["setTimeout"] });
  try {
    const { file } = fixture(dir);
    const old = join(dir, "old_other.jsonl");
    writeFileSync(old, readFileSync(file));
    const date = new Date(Date.now() - 3 * 86_400_000);
    utimesSync(old, date, date);
    await archive(file);
    let finished!: () => void;
    const completion = new Promise<void>((resolve) => { finished = resolve; });
    const ctx = {
      sessionManager: { getSessionFile: () => file, getSessionDir: () => dir },
      ui: { notify: () => finished() },
    };
    const extension = () => {
      const handlers: Record<string, any[]> = {};
      sessionSlim({ on: (name: string, handler: any) => (handlers[name] ??= []).push(handler), registerCommand() {} } as any,
        { deferStartupReload: true });
      return handlers;
    };
    const initial = extension();
    await initial.session_start[0]({ reason: "startup" }, ctx);
    initial.session_shutdown[0]();
    await restore(file);
    // Pi recreates extensions for switchSession and gives them the resume reason.
    const resumed = extension();
    await resumed.session_start[0]({ reason: "resume" }, ctx);
    t.mock.timers.tick(5_000);
    await completion;
    assert.ok(isArchived(old));
    assert.ok(!isArchived(file));
    resumed.session_shutdown[0]();
  } finally {
    if (saved.days === undefined) delete process.env.PI_SESSION_SLIM_DAYS;
    else process.env.PI_SESSION_SLIM_DAYS = saved.days;
    if (saved.agent === undefined) delete process.env.PI_CODING_AGENT_DIR;
    else process.env.PI_CODING_AGENT_DIR = saved.agent;
    rmSync(dir, { recursive: true, force: true });
  }
});

test("archiving preserves user and assistant PNG bytes while converting tool results", async () => {
  const dir = mkdtempSync(join(tmpdir(), "dahlia-slim-images-"));
  try {
    const chunk = (type: string, bytes: Buffer) => {
      const body = Buffer.concat([Buffer.from(type), bytes]);
      const result = Buffer.alloc(body.length + 8);
      result.writeUInt32BE(bytes.length);
      body.copy(result, 4);
      result.writeUInt32BE(crc32(body), body.length + 4);
      return result;
    };
    const header = Buffer.alloc(13);
    header.writeUInt32BE(64); header.writeUInt32BE(64, 4); header.set([8, 6, 0, 0, 0], 8);
    const pixels = Buffer.alloc(64 * 257);
    for (let i = 0; i < pixels.length; i++) pixels[i] = i % 257 === 0 ? 0 : (i * 97) % 256;
    const image = Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", header), chunk("IDAT", deflateSync(pixels, { level: 0 })), chunk("IEND", Buffer.alloc(0))]).toString("base64");
    const file = join(dir, "images.jsonl");
    const entries = [{ type: "session", id: "images", cwd: process.cwd() }, ...["user", "assistant", "toolResult"].map((role) => ({
      type: "message", id: role, message: { role, content: [{ type: "image", data: image, mimeType: "image/png" }] },
    }))];
    writeFileSync(file, entries.map((entry) => JSON.stringify(entry)).join("\n") + "\n");
    await archive(file, 80);
    await restore(file);
    const restored = readFileSync(file, "utf8").trim().split("\n").map((line) => JSON.parse(line));
    assert.deepEqual(restored.slice(0, 3), entries.slice(0, 3));
    assert.equal(restored[3].message.content[0].mimeType, "image/webp");
    assert.notEqual(restored[3].message.content[0].data, image);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
