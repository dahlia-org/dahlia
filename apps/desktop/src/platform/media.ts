import type { Utterance } from "../contract/api";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

export class Media {
  constructor(private helper: string) {}

  async record(cwd: string, ready: (stop: () => void) => void) {
    const child = Bun.spawn([this.helper, "record"], { cwd, stdin: "pipe", stderr: "pipe", stdout: "pipe" });
    const errors = new Response(child.stderr).text();
    const { value } = await child.stdout.getReader().read();
    let stopping = false;
    if (value) {
      try {
        ready(() => {
          stopping = true;
          child.stdin.end();
        });
      } catch (error) {
        child.stdin.end();
        await child.exited;
        throw error;
      }
    }
    if (await child.exited || !stopping) throw new Error((await errors).trim() || "録音が中断されました。");
  }

  async transcribe(cwd: string, signal: AbortSignal) {
    const child = Bun.spawn([this.helper, "transcribe"], { cwd, signal, stderr: "pipe", stdout: "pipe" });
    const [code, output, errors] = await Promise.all([child.exited, new Response(child.stdout).text(), new Response(child.stderr).text()]);
    if (code) throw new Error(errors.trim() || "文字起こしに失敗しました。");
    const lines: Utterance[] = JSON.parse(output);
    if (!Array.isArray(lines) || !lines.length || lines.some(line =>
      typeof line?.text !== "string" || !line.text.trim() ||
      (line.source !== "mic" && line.source !== "system") ||
      !Number.isSafeInteger(line.startMs) || !Number.isSafeInteger(line.endMs) ||
      line.startMs === null || line.endMs === null || line.startMs < 0 || line.endMs < line.startMs
    )) {
      throw new Error("発話または時刻を読み取れません。");
    }
    return lines;
  }

  async screenshot(signal: AbortSignal) {
    const dir = await mkdtemp(join(tmpdir(), "dahlia-shot-"));
    try {
      signal.throwIfAborted();
      const path = join(dir, "capture.jpg");
      const child = Bun.spawn(["/usr/sbin/screencapture", "-i", "-x", "-t", "jpg", path], { stderr: "ignore", signal });
      const file = Bun.file(path);
      if (await child.exited || !file.size) {
        throw new Error("撮影をキャンセルしたか、画面収録が許可されていません。システム設定の「プライバシーとセキュリティ」を確認してください。");
      }
      return { jpeg: await file.bytes(), created: file.lastModified };
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  }
}
