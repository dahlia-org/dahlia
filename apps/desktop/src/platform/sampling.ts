export async function sampleHelper<Value>(command:string[], interval:number, signal:AbortSignal, receive:(sample:Value)=>void,
  exclusions?:()=>readonly number[]) {
  const child = Bun.spawn(command,{
    stdin:"pipe", stdout:"pipe", stderr:"ignore", signal,
  });
  const reader = child.stdout.getReader();
  const decoder = new TextDecoder();
  try {
    while (!signal.aborted) {
      const excluded = exclusions?.();
      child.stdin.write(excluded ? JSON.stringify(excluded) + "\n" : "\n");
      await child.stdin.flush();
      let line = "";
      while (!line.endsWith("\n")) {
        const {done,value} = await reader.read();
        if (done) throw new Error("Mac の取得処理が終了しました。アクセス権と対象を確認してください。");
        line += decoder.decode(value,{stream:true});
      }
      // A caption window may have opened and closed during this sample.
      if (signal.aborted) return;
      if (excluded !== exclusions?.()) {
        child.stdin.write("discard\n");
        continue;
      }
      receive(JSON.parse(line));
      if (signal.aborted) return;
      await new Promise<void>(resolve=>{
        function finish() {
          clearTimeout(timer);
          signal.removeEventListener("abort",finish);
          resolve();
        }
        const timer = setTimeout(finish,interval);
        signal.addEventListener("abort",finish,{once:true});
      });
    }
  } finally {
    child.stdin.end();
    child.kill();
  }
}
