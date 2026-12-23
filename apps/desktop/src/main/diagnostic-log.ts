import type { DiagnosticEntry, DiagnosticEvent, DiagnosticRequests } from "../contract/diagnostics";
import type { RecordingJob } from "../contract/media";
import type { Handlers } from "../contract/request";
import type { diagnosticFile } from "../platform/diagnostic-file";

const limit = 2000;
type LogRequests = Pick<DiagnosticRequests, "diagnosticLog" | "clearDiagnosticLog" | "copyDiagnosticLog">;

export function diagnosticLog(file: ReturnType<typeof diagnosticFile>, copy: (text: string) => void) {
  let entries: DiagnosticEntry[] = [];
  let revision = 0;
  let temporary = false;
  let pending: Promise<void> | undefined;
  let lastPhase: RecordingJob["phase"] | undefined;
  const loaded = file.read().then(previous => {
    entries = previous.concat(entries).slice(-limit);
  }).catch(() => { temporary = true; });

  async function flush() {
    await loaded;
    let saved: number;
    const previousState = temporary;
    do {
      saved = revision;
      try { await file.write(entries.slice()); temporary = false; }
      catch { temporary = true; }
    } while (saved !== revision);
    if (temporary !== previousState) revision++;
    pending = undefined;
  }

  function persist() {
    revision++;
    return pending ??= flush();
  }

  function record(event: DiagnosticEvent) {
    entries.push({at:Date.now(), event});
    if (entries.length > limit) entries.shift();
    void persist();
  }

  function phase(next?: RecordingJob["phase"]) {
    if (next === lastPhase) return;
    lastPhase = next;
    record(next ?? "finished");
  }

  function snapshot() { return {revision, entries: entries.slice(), temporary}; }
  const requests: Handlers<LogRequests> = {
    async diagnosticLog(input) {
      await loaded;
      return input.revision === revision ? null : snapshot();
    },
    async clearDiagnosticLog() {
      await loaded;
      entries = [];
      await persist();
      return snapshot();
    },
    copyDiagnosticLog({text}) {
      if (typeof text !== "string" || text.length > 512 * 1024 || !text.trim()) throw new Error("Invalid log selection");
      copy(text);
    },
  };
  record("launch");
  return {record, phase, requests, settled: () => pending};
}
