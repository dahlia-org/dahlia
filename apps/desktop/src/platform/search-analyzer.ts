import type { SearchAnalyzer, SearchToken } from "../contract/search-dictionary";

const unavailable = () => new Error("検索辞書を読み込めませんでした。");

export async function openSearchAnalyzer(executable: string, paths: {system?: string; user?: string}, signal: AbortSignal): Promise<SearchAnalyzer> {
  signal.throwIfAborted();
  const child = Bun.spawn([executable], {stdin: "pipe", stdout: "pipe", stderr: "ignore"});
  const reader = child.stdout.getReader();
  const decoder = new TextDecoder("utf-8", {fatal: true});
  let closed = false;
  function close() {
    if (closed) return;
    closed = true;
    child.kill();
    void reader.cancel().catch(() => {});
  }
  async function exchange(data: unknown) {
    if (closed) throw unavailable();
    const timer = setTimeout(close, 30_000);
    try {
      child.stdin.write(JSON.stringify(data) + "\n");
      await child.stdin.flush();
      let line = "";
      while (!line.endsWith("\n")) {
        const {value, done} = await reader.read();
        if (done) throw unavailable();
        line += decoder.decode(value, {stream: true});
      }
      return line.trimEnd();
    } catch {
      close();
      throw unavailable();
    } finally { clearTimeout(timer); }
  }
  signal.addEventListener("abort", close, {once: true});
  try {
    if (await exchange(paths) !== "ready") throw unavailable();
    signal.throwIfAborted();
  } catch (error) {
    close();
    throw error;
  } finally { signal.removeEventListener("abort", close); }
  let tail = Promise.resolve();
  return {
    close,
    tokenize(fields, request) {
      const result = tail.then(async () => {
        request?.throwIfAborted();
        const tokens: SearchToken[][] = JSON.parse(await exchange(fields));
        if (tokens.length !== fields.length || !tokens.every(Array.isArray)) throw unavailable();
        request?.throwIfAborted();
        return tokens;
      });
      tail = result.then(() => {}, () => {});
      return result;
    },
  };
}
