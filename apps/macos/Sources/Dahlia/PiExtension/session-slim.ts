// Loads the bundled pi-session-slim into chat processes.
import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import sessionSlim from "./pi-session-slim/index.js";

/** Points a session at `cwd`, the folder Pi runs it in, as `PiChatSessionFiles.setWorkingDirectory` does before launch. */
export function setSessionCwd(file: string, cwd: string) {
  const text = readFileSync(file, "utf8");
  const end = text.indexOf("\n");
  const header = JSON.parse(end < 0 ? text : text.slice(0, end));
  if (header.cwd === cwd) return;
  header.cwd = cwd;
  const tmp = `${file}.${process.pid}.tmp`;
  writeFileSync(tmp, JSON.stringify(header) + (end < 0 ? "" : text.slice(end)), { mode: 0o600 });
  renameSync(tmp, file);
}

export function registerSessionSlim(pi: any, bridge?: (ctx: any, method: string, payload: any) => Promise<any>) {
  sessionSlim(pi, bridge ? {
    // RPC cannot answer UI bridge requests until startup hooks finish. Dahlia reloads after get_state instead.
    deferStartupReload: true,
    ready: async (success, ctx) => { await bridge(ctx, "sessionSlimReady", { success }); },
  } : {});
  // Restoration brings back the archived header. Reapply the configured folder before Pi opens it.
  pi.on("session_before_switch", (event: any) => {
    if (event.targetSessionFile && existsSync(event.targetSessionFile)) setSessionCwd(event.targetSessionFile, process.cwd());
  });
}
