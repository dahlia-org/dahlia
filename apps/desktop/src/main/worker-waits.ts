import { workerActive, type WorkerSummary } from "../contract/tasks";
import type { ToolReviews } from "./tool-reviews";

type Observation<Item> = {
  timeout:number; signal:AbortSignal; reviews:ToolReviews;
  read:()=>Item; active:(item:Item)=>boolean; start?:(item:Item)=>Promise<void>|undefined;
  blocked?:(item:Item)=>boolean;
};
type Request=Omit<Observation<WorkerSummary>,"active"|"start"|"blocked"> & {origin:string;agent:string};
type Result<Item> = {item:Item; reason:"settled"|"timeout"|"stopped"|"deferred"};
export type WorkerBlocked=(agent:string,item:WorkerSummary)=>boolean;

export class WorkerWaits {
  private listeners=new Set<()=>void>();
  private scheduled=false;

  constructor(private start?:(origin:string,agent:string,runId:string)=>Promise<void>,private blocked?:WorkerBlocked) {}

  refresh() {
    if (!this.listeners.size || this.scheduled) return;
    this.scheduled=true;
    queueMicrotask(()=>{
      this.scheduled=false;
      for (const check of this.listeners) check();
    });
  }

  wait({origin,agent,...request}:Request) {
    return this.observe({...request,active:workerActive,blocked:item=>this.blocked?.(agent,item) ?? false,
      start:item=>item.status==="pending" ? this.start?.(origin,agent,item.runId) : undefined});
  }

  async observe<Item extends {title:string}>({timeout,signal,reviews,read,active,start,blocked}:Observation<Item>):Promise<Result<Item>> {
    signal.throwIfAborted();
    const first=read();
    if (!active(first)) return {item:first,reason:"settled"};
    if (blocked?.(first)) return {item:first,reason:"deferred"};
    const result=Promise.withResolvers<Result<Item>>();
    let starting=false;
    const check=(reason?:"timeout"|"stopped")=>{
      try {
        signal.throwIfAborted();
        const item=read();
        if (reason || !active(item)) result.resolve({item,reason:reason ?? "settled"});
        else if (blocked?.(item)) result.resolve({item,reason:"deferred"});
        else if (start && !starting) {
          const started=start(item);
          if (started) {
            starting=true;
            void started.catch(result.reject).finally(()=>{starting=false;});
          }
        }
      } catch (error) { result.reject(error); }
    };
    const update=()=>check();
    const abort=()=>result.reject(signal.reason);
    const close=reviews.waiting(first,Date.now()+timeout,()=>check("stopped"));
    const timer=setTimeout(()=>check("timeout"),timeout);
    signal.addEventListener("abort",abort,{once:true});
    this.listeners.add(update);
    try {
      update();
      return await result.promise;
    } finally {
      this.listeners.delete(update);
      signal.removeEventListener("abort",abort);
      clearTimeout(timer);
      close();
    }
  }
}
