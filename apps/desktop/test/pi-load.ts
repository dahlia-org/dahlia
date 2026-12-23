import { readReply } from "../src/platform/pi";

type Worker={pid:number;stdout:ReadableStream<Uint8Array>;exited:Promise<number>};

export async function measurePiLoad(start:()=>Worker,requests:number,parallel:number) {
  const running=new Set<number>();
  const started=performance.now();
  let remaining=requests,peak=0,completed=0;
  async function run() {
    while (remaining>0) {
      remaining--;
      const worker=start();
      running.add(worker.pid);
      try {
        const [code,reply]=await Promise.all([worker.exited,readReply(worker.stdout,()=>{})]);
        if (code!==0 || reply!=="次回は月曜日") throw new Error("Concurrent SDK response failed");
        completed++;
      } finally { running.delete(worker.pid); }
    }
  }
  const work=Promise.allSettled(Array.from({length:parallel},run));
  while (running.size) {
    const sample=Bun.spawn(["/bin/ps","-o","rss=","-p",[...running].join(",")],{stdout:"pipe",stderr:"ignore"});
    const values=await new Response(sample.stdout).text();
    await sample.exited;
    const total=values.trim().split(/\s+/).reduce((sum,value)=>sum+Number(value),0);
    peak=Math.max(peak,total);
    await Bun.sleep(40);
  }
  for (const result of await work) if (result.status==="rejected") throw result.reason;
  if (!peak || completed!==requests) throw new Error("Missing worker samples");
  console.log(`Pi: ${requests} requests, ${parallel} simultaneous, ${Math.round(performance.now()-started)} ms, peak summed RSS ${Math.round(peak/1024)} MiB`);
}
