import type { GenerationScheduler, GenerationScheduling } from "../contract/provider";

export const generationLimit=3;
const maxWaiting=12;

type Waiter={background:boolean;resume:()=>void};

export class GenerationSlots implements GenerationScheduler {
  private running=0;
  private waiting:Waiter[]=[];
  private overtakes=0;

  async run<Result>(signal:AbortSignal,{background=false,onWaiting}:GenerationScheduling,start:()=>Promise<Result>) {
    signal.throwIfAborted();
    const queued=this.running>=generationLimit;
    if (queued) {
      if (this.waiting.length>=maxWaiting) throw new Error("AI の実行待ちがいっぱいです。しばらくしてから再試行してください。");
      onWaiting?.(true);
      try { await this.enqueue(signal,background); }
      catch (error) { onWaiting?.(false); throw error; }
    } else this.running++;
    try {
      if (queued) onWaiting?.(false);
      signal.throwIfAborted();
      return await start();
    } finally { this.release(); }
  }

  private enqueue(signal:AbortSignal,background:boolean) {
    return new Promise<void>((resolve,reject)=>{
      signal.throwIfAborted();
      const cancel=()=>{
        this.waiting.splice(this.waiting.indexOf(waiter),1);
        reject(signal.reason);
      };
      const waiter={background,resume(){signal.removeEventListener("abort",cancel); resolve();}};
      this.waiting.push(waiter);
      signal.addEventListener("abort",cancel,{once:true});
    });
  }

  private release() {
    if (!this.waiting.length) {
      this.running--;
      this.overtakes=0;
      return;
    }
    const preferred=this.overtakes<generationLimit ? this.waiting.findIndex(item=>!item.background) : 0;
    const index=Math.max(0,preferred);
    this.overtakes=index ? this.overtakes+1 : 0;
    this.waiting.splice(index,1)[0]!.resume();
  }
}
