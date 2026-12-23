import { open, rename, unlink, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { diagnosticEvents, type DiagnosticEntry, type DiagnosticEvent } from "../contract/diagnostics";

const maxBytes = 256 * 1024;
const allowed = new Set<string>(diagnosticEvents);

function decode(line: string): DiagnosticEntry[] {
  const [time, event, extra] = line.split(" ");
  const at = Number(time);
  if (!Number.isSafeInteger(at) || at <= 0 || at > 8.64e15 || extra !== undefined || !event || !allowed.has(event)) return [];
  return [{ at, event: event as DiagnosticEvent }];
}

export function diagnosticFile(root: string) {
  const path = join(root, "diagnostics.log");
  return {
    async read() {
      const file = await open(path, "r").catch((error: NodeJS.ErrnoException) => {
        if (error.code !== "ENOENT") throw error;
      });
      if (!file) return [];
      try {
        const buffer = Buffer.alloc(maxBytes);
        const {bytesRead} = await file.read(buffer, 0, maxBytes, Math.max(0, (await file.stat()).size - maxBytes));
        return buffer.toString("utf8", 0, bytesRead).split("\n").flatMap(decode);
      } finally { await file.close(); }
    },
    async write(entries: DiagnosticEntry[]) {
      const temporary = `${path}.${crypto.randomUUID()}`;
      const text = entries.filter(entry => allowed.has(entry.event)).map(({at,event}) => `${at} ${event}\n`).join("");
      try {
        await writeFile(temporary, text, {mode:0o600, flag:"wx"});
        await rename(temporary, path);
      } finally { await unlink(temporary).catch(() => {}); }
    },
  };
}
