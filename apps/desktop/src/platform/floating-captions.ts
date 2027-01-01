import type { DisplayLanguage } from "../contract/appearance";
import type { AudioInput } from "../contract/media";

export type CaptionLine = {text:string; partial:boolean; translation?:string; translationFailed?:boolean};
export type CaptionPreview = Partial<Record<AudioInput, readonly CaptionLine[]>>;
export type CaptionDisplay = (read:()=>CaptionPreview, ready:()=>void, signal:AbortSignal)=>Promise<void>;

// Keep closing helpers excluded until their windows have actually disappeared.
let captionProcesses: readonly number[] = [];
export const captionProcessSnapshot = () => captionProcesses;

export function floatingCaptions(helper:string, style:()=>{language:DisplayLanguage; textSize:number}):CaptionDisplay {
  let anchor: [number,number] | undefined;
  return async (read, ready, signal) => {
    signal.throwIfAborted();
    const child = Bun.spawn([helper,"caption-overlay"],{stdin:"pipe", stdout:"pipe", stderr:"ignore"});
    captionProcesses = [...captionProcesses, child.pid];
    void child.exited.then(() => {
      captionProcesses = captionProcesses.filter(pid => pid !== child.pid);
    });
    let opened = false;
    let writing = false;
    let previous = "";
    const initial = anchor;
    function terminate() { if (child.exitCode === null && child.signalCode === null) child.kill(); }
    const timeout = setTimeout(terminate, 10_000);
    async function update() {
      if (writing || signal.aborted || child.exitCode !== null) return;
      writing = true;
      try {
        const frame = JSON.stringify({...read(),...style(),anchor:initial});
        if (previous === frame) return;
        child.stdin.write(frame + "\n");
        await child.stdin.flush();
        previous = frame;
      } catch { terminate(); }
      finally { writing = false; }
    }
    signal.addEventListener("abort",terminate,{once:true});
    const timer = setInterval(update,200);
    try {
      void update();
      const reader = child.stdout.getReader();
      const decoder = new TextDecoder();
      let pending = "";
      while (!signal.aborted) {
        const {done,value} = await reader.read();
        if (done) break;
        const lines = (pending+decoder.decode(value,{stream:true})).split("\n");
        pending = lines.pop()!;
        if (pending.length > 128) throw new Error("Invalid caption window message");
        for (const line of lines) {
          if (signal.aborted) return;
          if (line === "ready" && !opened) {
            opened = true;
            clearTimeout(timeout);
            ready();
          } else {
            const point:unknown = JSON.parse(line);
            if (!Array.isArray(point) || point.length !== 2 || !point.every(Number.isFinite)) throw new Error("Invalid caption position");
            anchor = [point[0],point[1]];
          }
        }
      }
      if (!signal.aborted && (await child.exited || !opened || pending)) throw new Error("Caption window failed");
    } finally {
      clearInterval(timer);
      clearTimeout(timeout);
      signal.removeEventListener("abort",terminate);
      terminate();
      await child.exited;
    }
  };
}
