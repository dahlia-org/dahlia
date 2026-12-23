import type { Supervision } from "../../storage/supervision";
import { position, string, text, tool, type Args } from "../tool-input";
import type { ToolReviews } from "../tool-reviews";
import type { WorkerWaits } from "../worker-waits";
import type { WorkerProposal } from "./worker-history";

export const waitTool=tool("thread_wait", "Wait once for this agent's current task run. Pass exactly one of task_id (including pending tasks) or thread_id. Prefer the receipt's run_id. Returns status only, never content. On deferral, timeout or stop, end your turn; do not poll or cancel the task.",{
  task_id:text,thread_id:text,run_id:text,timeout_ms:{type:"integer",minimum:1,maximum:60000},
},[]);

type Context={workers:Supervision; agent:string; origin:string; current:()=>boolean; signal:AbortSignal; reviews:ToolReviews; waits:WorkerWaits};

export function prepareWait({workers,agent,origin,current,signal,reviews,waits}:Context,args:Args):WorkerProposal {
  const timeout=position(args.timeout_ms===undefined ? 30000 : args.timeout_ms);
  if (!timeout || timeout>60000 || (args.task_id===undefined)===(args.thread_id===undefined)) throw new Error("Invalid wait");
  const target=args.task_id===undefined ? {thread:string(args.thread_id)} : {id:string(args.task_id)};
  const item=workers.run(agent,target,args.run_id===undefined ? undefined : string(args.run_id));
  const read=()=>{
    if (!current()) throw new Error("Context changed");
    return workers.run(agent,{id:item.id},item.runId);
  };
  return {review:{kind:"workers",action:"wait",item,timeout},apply:async()=>{
    const {reason}=await waits.wait({agent,origin,signal,timeout,reviews,read});
    const latest=read();
    return {task_id:item.id,thread_id:latest.thread,run_id:item.runId,status:latest.status,
      notice:latest.status==="completed" ? latest.notice : undefined,timed_out:reason==="timeout",stopped:reason==="stopped",deferred:reason==="deferred",
      next:reason!=="settled" ? "End this turn. Do not wait again. Check the inbox later."
        : latest.status==="completed" ? "Use thread_read with task_id and run_id for a separately confirmed result." : undefined};
  }};
}
