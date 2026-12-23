let compiling=0;

export async function compileBoard(input:Record<string,unknown>) {
  if (compiling>=2) throw new Error("別の Canvas を描画中です。");
  const entry = import.meta.file.endsWith(".ts") ? "./canvas-worker.ts" : "./canvas-worker.js";
  const worker = new Worker(new URL(entry,import.meta.url));
  const result = Promise.withResolvers<string|null>();
  const timer = setTimeout(()=>result.reject(new Error("Canvas の検証がタイムアウトしました。")),10_000);
  compiling++;
  try {
    worker.onmessage=event=>result.resolve(event.data);
    worker.onerror=()=>result.reject(new Error("Canvas を検証できませんでした。"));
    worker.postMessage(input);
    const error=await result.promise;
    if (error!==null) throw new Error(`canvas/v1: ${String(error).slice(0,320)}`);
  } finally {
    compiling--;
    clearTimeout(timer);
    worker.terminate();
  }
}
