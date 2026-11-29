// index.ts
import { createHash } from "node:crypto";
import {
  appendFileSync,
  closeSync,
  createReadStream,
  createWriteStream,
  existsSync,
  lstatSync,
  openSync,
  readdirSync,
  readSync,
  renameSync,
  rmSync,
  statSync,
  utimesSync,
  writeFileSync
} from "node:fs";
import { availableParallelism, homedir } from "node:os";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { pipeline } from "node:stream/promises";
import { Worker } from "node:worker_threads";
import * as zlib from "node:zlib";
var STUB_LINE_MAX = 16 * 1024;
var MIN_SIZE = 64 * 1024;
var MIN_IMAGE = 4096;
var QUEUE_BYTES = 8e6;
var TMP = /\.jsonl(\.zst|\.slim)?\.\d+\.tmp$/;
var zstOf = (file) => `${file}.zst`;
var isArchived = (file) => existsSync(zstOf(file));
var lines = (file) => createInterface({ input: createReadStream(file, "utf8"), crlfDelay: Infinity });
function imageMessage(line) {
  if (!line.includes('"image/')) return;
  let entry;
  try {
    entry = JSON.parse(line);
  } catch {
    return;
  }
  if (entry?.type !== "message" || entry.message?.role !== "toolResult") return;
  if (!Array.isArray(entry.message.content)) return;
  if (JSON.stringify(entry) !== line) return;
  const images = entry.message.content.filter(
    (block) => block?.type === "image" && typeof block.data === "string" && (block.mimeType === "image/png" || block.mimeType === "image/webp")
  );
  return { entry, images };
}
function skeleton(line) {
  try {
    const header = JSON.parse(line);
    if (header?.type === "session") {
      delete header.cwd;
      return JSON.stringify(Object.fromEntries(Object.entries(header).sort(([a], [b]) => a.localeCompare(b))));
    }
  } catch {
  }
  const message = imageMessage(line);
  if (!message || message.images.length === 0) return line;
  for (const image of message.images) {
    image.data = "";
    image.mimeType = "image";
  }
  return JSON.stringify(message.entry);
}
var POOL = Math.max(1, Math.min(4, availableParallelism() - 1));
var pool = [];
var pending = [];
var idle = [];
var nextId = 0;
var waiting = /* @__PURE__ */ new Map();
function workerAt(slot) {
  const existing = pool[slot];
  if (existing) return existing;
  const w = new Worker(new URL("./webp.mjs", import.meta.url));
  const settle = (id) => {
    const entry = waiting.get(id);
    waiting.delete(id);
    if (entry && --pending[slot] === 0) {
      w.unref();
      idle[slot] = setTimeout(() => {
        if (pool[slot] !== w || pending[slot] !== 0) return;
        pool[slot] = void 0;
        void w.terminate();
      }, 6e4).unref();
    }
    return entry;
  };
  w.on("message", ({ id, data, error }) => {
    const entry = settle(id);
    if (error) entry?.reject(new Error(error));
    else entry?.resolve(data);
  });
  w.on("error", (error) => {
    const failure = error instanceof Error ? error : new Error(String(error));
    for (const [id, entry] of waiting) if (entry.slot === slot) settle(id)?.reject(failure);
    pool[slot] = void 0;
  });
  pool[slot] = w;
  pending[slot] = 0;
  return w;
}
function toWebp(data, quality) {
  let slot = 0;
  for (let i = 1; i < POOL; i++) if ((pending[i] ?? 0) < (pending[slot] ?? 0)) slot = i;
  return new Promise((resolve2, reject) => {
    const w = workerAt(slot);
    clearTimeout(idle[slot]);
    waiting.set(nextId, { resolve: resolve2, reject, slot });
    if (pending[slot]++ === 0) w.ref();
    w.postMessage({ id: nextId++, data, quality });
  });
}
var imageFailures = 0;
async function smaller(png, quality, stats) {
  if (png.length < MIN_IMAGE) return void 0;
  const webp = await toWebp(png, quality).catch(() => {
    imageFailures++;
    if (stats) stats.imageErrors++;
    return void 0;
  });
  return webp && webp.length < png.length ? webp : void 0;
}
async function slimLine(line, quality, stats) {
  const message = imageMessage(line);
  if (!message) return line;
  let changed = false;
  for (const image of message.images) {
    if (image.mimeType !== "image/png") continue;
    const webp = await smaller(image.data, quality, stats);
    if (!webp) continue;
    image.data = webp;
    image.mimeType = "image/webp";
    changed = true;
  }
  return changed ? JSON.stringify(message.entry) : line;
}
async function buildStub(file) {
  let header;
  let first;
  let last;
  let name;
  let tail;
  for await (const line of lines(file)) {
    if (!line) continue;
    tail = line;
    if (header === void 0) {
      if (JSON.parse(line).type !== "session") throw new Error("not a pi session");
      header = line;
      continue;
    }
    if (line.length > STUB_LINE_MAX) continue;
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue;
    }
    if (entry.type === "session_info") name = line;
    const role = entry.type === "message" ? entry.message?.role : void 0;
    if (role === "user") first ??= line;
    if (role === "user" || role === "assistant") last = line;
  }
  if (header === void 0) throw new Error("empty session");
  const kept = /* @__PURE__ */ new Set([header, first, last, name]);
  kept.delete(tail);
  kept.add(tail);
  return [...kept].filter((l) => l !== void 0).join("\n") + "\n";
}
async function sha256(source) {
  const hash = createHash("sha256");
  for await (const chunk of source) hash.update(chunk);
  return hash.digest("hex");
}
async function skeletonHash(file) {
  const hash = createHash("sha256");
  for await (const line of lines(file)) hash.update(`${skeleton(line)}
`);
  return hash.digest("hex");
}
async function archive(file, quality = 0, stats) {
  const zst = zstOf(file);
  if (existsSync(zst)) return 0;
  if (typeof zlib.createZstdCompress !== "function") throw new Error("zstd compression needs Node 22.19 or later");
  const before = statSync(file);
  const tmp = `${zst}.${process.pid}.tmp`;
  const stubTmp = `${file}.${process.pid}.tmp`;
  const slimTmp = `${file}.slim.${process.pid}.tmp`;
  try {
    let source = file;
    if (quality > 0) {
      let changed = false;
      await pipeline(
        lines(file),
        // Lines convert concurrently so every worker is busy, and are written in their order.
        // The bytes held back are capped, so a slow image cannot pull the whole file into memory.
        async function* (source2) {
          const queue = [];
          let head = 0;
          let held = 0;
          async function next() {
            const { line, slim } = queue[head];
            queue[head++] = void 0;
            if (head * 2 >= queue.length) {
              queue.splice(0, head);
              head = 0;
            }
            held -= line.length;
            const out = await slim;
            changed ||= out !== line;
            return `${out}
`;
          }
          for await (const line of source2) {
            queue.push({ line, slim: slimLine(line, quality, stats) });
            held += line.length;
            while (held > QUEUE_BYTES) yield await next();
          }
          while (head < queue.length) yield await next();
        },
        createWriteStream(slimTmp, { mode: 384 })
      );
      if (changed) {
        if (await skeletonHash(file) !== await skeletonHash(slimTmp)) {
          throw new Error("WebP conversion changed more than the images");
        }
        source = slimTmp;
      }
    }
    const compress = zlib.createZstdCompress({
      params: {
        [zlib.constants.ZSTD_c_compressionLevel]: 9,
        // 19 is 30x slower for under 1% on real sessions
        // Long-range matching over 128 MB, the largest window a default decoder
        // (`zstd -d`, node) accepts. Sessions repeat prompts and tool output far apart.
        [zlib.constants.ZSTD_c_enableLongDistanceMatching]: 1,
        [zlib.constants.ZSTD_c_windowLog]: 27
      }
    });
    await pipeline(createReadStream(source), compress, createWriteStream(tmp, { mode: 384 }));
    const [original, roundTrip] = await Promise.all([
      sha256(createReadStream(source)),
      pipeline(createReadStream(tmp), zlib.createZstdDecompress(), sha256)
    ]);
    if (original !== roundTrip) throw new Error("archive does not match the session");
    const stub = await buildStub(source);
    const now = statSync(file);
    if (now.size !== before.size || now.mtimeMs !== before.mtimeMs) throw new Error("session changed while archiving");
    writeFileSync(stubTmp, stub, { mode: before.mode & 511 });
    utimesSync(stubTmp, before.atime, before.mtime);
    renameSync(tmp, zst);
    renameSync(stubTmp, file);
    return before.size - statSync(zst).size - Buffer.byteLength(stub);
  } finally {
    for (const f of [tmp, stubTmp, slimTmp]) rmSync(f, { force: true });
  }
}
async function restore(file) {
  const zst = zstOf(file);
  if (!existsSync(zst)) return false;
  if (typeof zlib.createZstdDecompress !== "function") throw new Error("zstd restoration needs Node 22.19 or later");
  const before = existsSync(file) ? statSync(file, { bigint: true }) : void 0;
  const tmp = `${file}.${process.pid}.tmp`;
  try {
    const mode = existsSync(file) ? statSync(file).mode & 511 : 384;
    await pipeline(createReadStream(zst), zlib.createZstdDecompress(), createWriteStream(tmp, { mode }));
    const extra = /* @__PURE__ */ new Map();
    if (existsSync(file)) {
      for await (const line of lines(file)) if (line) extra.set(skeleton(line), line);
    }
    for await (const line of lines(tmp)) {
      extra.delete(skeleton(line));
      if (extra.size === 0) break;
    }
    if (extra.size > 0) {
      const size = statSync(tmp).size;
      const tail = Buffer.alloc(1);
      const fd = openSync(tmp, "r");
      try {
        if (size > 0) readSync(fd, tail, 0, 1, size - 1);
      } finally {
        closeSync(fd);
      }
      appendFileSync(tmp, (size > 0 && tail[0] !== 10 ? "\n" : "") + [...extra.values()].join("\n") + "\n");
    }
    const after = existsSync(file) ? statSync(file, { bigint: true }) : void 0;
    if (before ? !after || before.dev !== after.dev || before.ino !== after.ino || before.size !== after.size || before.mtimeNs !== after.mtimeNs : after) {
      throw new Error("session changed while restoring; original and archive kept, retry restoration");
    }
    renameSync(tmp, file);
    rmSync(zst, { force: true });
    return true;
  } finally {
    rmSync(tmp, { force: true });
  }
}
function walk(roots) {
  const out = /* @__PURE__ */ new Set();
  for (const root of roots) {
    let entries;
    try {
      entries = readdirSync(root, { recursive: true, withFileTypes: true });
    } catch {
      continue;
    }
    for (const e of entries) if (e.isFile()) out.add(join(e.parentPath, e.name));
  }
  return [...out];
}
async function archiveOld(roots, days, opts = {}) {
  const cutoff = Date.now() - days * 864e5;
  const result = { files: 0, saved: 0, errors: [], imageErrors: 0 };
  for (const file of walk(roots)) {
    if (opts.signal?.aborted) break;
    try {
      const st = lstatSync(file);
      if (TMP.test(file)) {
        if (st.mtimeMs < Date.now() - 864e5) rmSync(file, { force: true });
        continue;
      }
      if (!file.endsWith(".jsonl") || file === opts.skip || st.size < MIN_SIZE || st.mtimeMs > cutoff) continue;
      if (isArchived(file)) continue;
      result.saved += await archive(file, opts.quality, result);
      result.files++;
      opts.onFile?.();
    } catch (error) {
      result.errors.push(`${file}: ${error.message}`);
    }
  }
  return result;
}
async function restoreAll(roots) {
  const result = { files: 0, saved: 0, errors: [], imageErrors: 0 };
  for (const zst of walk(roots)) {
    if (!zst.endsWith(".jsonl.zst")) continue;
    try {
      if (await restore(zst.slice(0, -4))) result.files++;
    } catch (error) {
      result.errors.push(`${zst}: ${error.message}`);
    }
  }
  return result;
}
var mb = (bytes) => `${(bytes / 1e6).toFixed(1)} MB`;
function sessionSlim(pi, options = {}) {
  const supported = typeof zlib.createZstdCompress === "function";
  if (!supported) {
    pi.on("session_start", (_e, ctx) => ctx.ui.notify("pi-session-slim needs Node 22.19 or later; compression is disabled.", "warning"));
  }
  const agentDir = process.env.PI_CODING_AGENT_DIR ?? join(homedir(), ".pi", "agent");
  const lock = join(agentDir, "session-slim.lock");
  const done = join(agentDir, "session-slim.done");
  const envDays = Number(process.env.PI_SESSION_SLIM_DAYS ?? process.env.PI_SESSION_ZSTD_DAYS ?? 7);
  const envQuality = Number(process.env.PI_SESSION_SLIM_WEBP ?? 80);
  const quality = supported && envQuality > 0 && envQuality <= 100 ? envQuality : 0;
  const roots = (ctx) => [
    join(agentDir, "sessions"),
    ctx.sessionManager.getSessionDir()
    // --session-dir, PI_CODING_AGENT_SESSION_DIR, settings
  ];
  const age = (file) => {
    try {
      return Date.now() - statSync(file).mtimeMs;
    } catch {
      return Number.POSITIVE_INFINITY;
    }
  };
  let abort;
  let timer;
  let reloaded;
  let resumeFailed = false;
  pi.on("input", () => resumeFailed ? { action: "handled" } : void 0);
  const report = (ctx, verb, r) => ctx.ui.notify(
    `${verb} ${r.files} session(s)${r.saved ? `, saved ${mb(r.saved)}` : ""}` + (r.imageErrors ? `
${r.imageErrors} PNG image(s) could not be converted and were kept as PNG` : "") + (r.errors.length ? `
${r.errors.length} failed:
${r.errors.slice(0, 5).join("\n")}` : ""),
    r.errors.length || r.imageErrors ? "warning" : "info"
  );
  async function run(ctx, days, skip) {
    if (age(lock) < 6e5) return void 0;
    rmSync(lock, { force: true });
    try {
      writeFileSync(lock, String(process.pid), { flag: "wx" });
    } catch {
      return void 0;
    }
    abort = new AbortController();
    try {
      const result = await archiveOld(roots(ctx), days, {
        skip,
        quality,
        signal: abort.signal,
        onFile: () => utimesSync(lock, /* @__PURE__ */ new Date(), /* @__PURE__ */ new Date())
      });
      if (!abort.signal.aborted) writeFileSync(done, "");
      return result;
    } finally {
      rmSync(lock, { force: true });
    }
  }
  if (quality > 0) {
    pi.on("tool_result", async (event) => {
      let changed = false;
      const content = await Promise.all(
        event.content.map(async (block) => {
          if (block.type !== "image" || block.mimeType !== "image/png") return block;
          const data = await smaller(block.data, quality);
          if (!data) return block;
          changed = true;
          return { ...block, data, mimeType: "image/webp" };
        })
      );
      if (changed) return { content, structuredContent: event.structuredContent };
    });
  }
  pi.on("session_start", async (event, ctx) => {
    if (event.reason !== "startup" && !(options.deferStartupReload && event.reason === "resume")) return;
    const file = ctx.sessionManager.getSessionFile();
    if (file && isArchived(file) && options.deferStartupReload) resumeFailed = true;
    if (file && isArchived(file) && !options.deferStartupReload) {
      const success = await new Promise((done2) => {
        const timeout = setTimeout(() => done2(false), options.reloadTimeout ?? 6e4);
        timeout.unref();
        reloaded = (success2) => {
          clearTimeout(timeout);
          done2(success2);
        };
        pi.sendUserMessage("/session-slim reload", { expandPromptTemplates: true });
      });
      resumeFailed = !success;
      await options.ready?.(success, ctx);
      if (!success) {
        ctx.ui.notify("pi-session-slim: could not restore the session; chat was not started.", "error");
        return;
      }
    }
    if (!supported || !(envDays > 0) || age(done) < 6 * 36e5) return;
    timer = setTimeout(() => {
      run(ctx, envDays, file).then((r) => {
        if (r && (r.files || r.errors.length || r.imageErrors)) report(ctx, "pi-session-slim: archived", r);
      }).catch(() => {
      });
    }, 5e3);
    timer.unref();
  });
  pi.on("session_before_switch", async (event, ctx) => {
    if (!event.targetSessionFile) return;
    try {
      await restore(resolve(event.targetSessionFile));
    } catch (error) {
      ctx.ui.notify(`pi-session-slim: could not restore the session: ${error.message}`, "error");
      return { cancel: true };
    }
  });
  pi.on("session_shutdown", () => {
    clearTimeout(timer);
    abort?.abort();
  });
  pi.registerCommand("session-slim", {
    description: "Compress old sessions with zstd: status | run [days] | restore",
    handler: async (args, ctx) => {
      const [sub, arg] = (args.trim() || "status").split(/\s+/);
      const current = ctx.sessionManager.getSessionFile();
      if (sub === "reload") {
        let success = false;
        let reported = false;
        try {
          if (current) success = !(await ctx.switchSession(current, {
            withSession: async (next) => {
              if (options.deferStartupReload) {
                resumeFailed = isArchived(current);
                await options.ready?.(!resumeFailed, next);
                reported = true;
              }
            }
          })).cancelled && !isArchived(current);
        } finally {
          reloaded?.(success);
          if (options.deferStartupReload && !reported) {
            resumeFailed = !success;
            await options.ready?.(success, ctx);
          }
        }
        return;
      }
      if (sub === "run") {
        const days = arg === void 0 ? envDays || 7 : Number(arg);
        if (!(days >= 0)) return ctx.ui.notify("Usage: /session-slim run [days]", "error");
        const result = await run(ctx, days, current);
        if (!result) return ctx.ui.notify("Another pi is archiving sessions right now.", "warning");
        return report(ctx, "Archived", result);
      }
      if (sub === "restore") return report(ctx, "Restored", await restoreAll(roots(ctx)));
      if (sub !== "status") return ctx.ui.notify("Usage: /session-slim [status | run [days] | restore]", "error");
      let archived = 0;
      let archivedBytes = 0;
      let plain = 0;
      let plainBytes = 0;
      let orphans = 0;
      let orphanBytes = 0;
      for (const file of walk(roots(ctx))) {
        if (file.endsWith(".jsonl.zst")) {
          archived++;
          archivedBytes += statSync(file).size;
          if (!existsSync(file.slice(0, -4))) {
            orphans++;
            orphanBytes += statSync(file).size;
          }
        } else if (file.endsWith(".jsonl") && !isArchived(file)) {
          plain++;
          plainBytes += statSync(file).size;
        }
      }
      ctx.ui.notify(
        `Archived: ${archived} session(s), ${mb(archivedBytes)} on disk
Not archived: ${plain} session(s), ${mb(plainBytes)}
` + (orphans ? `Archives without a stub: ${orphans}, ${mb(orphanBytes)} (recover with /session-slim restore)
` : "") + (envDays > 0 ? `Sessions idle for ${envDays} day(s) are archived automatically.` : "Automatic archiving is off.") + `
${quality > 0 ? `PNG images become WebP (quality ${quality}).` : "Images are kept as they are."}` + (imageFailures ? `
${imageFailures} PNG image(s) could not be converted since pi started and were kept as PNG.` : ""),
        "info"
      );
    }
  });
}
export {
  archive,
  archiveOld,
  sessionSlim as default,
  isArchived,
  restore,
  restoreAll,
  toWebp,
  zstOf
};
