import { workerActive } from "../../contract/tasks";
import type { TaskStore } from "../../storage/tasks";
import { string, text, tool, type Args } from "../tool-input";
import { verifyWorker, type WorkerProposal } from "./worker-history";

export const interrupt=tool("thread_interrupt", "Propose stopping one run by run_id. Without run_id, stop current work and all queued requests for this task. Does not disable a schedule.",
  {task_id:text,run_id:text},["task_id"]);

export function prepareInterrupt(tasks:TaskStore,agent:string,args:Args,stopped?:(id:string)=>void):WorkerProposal {
  const id=string(args.task_id);
  const runId=args.run_id===undefined ? undefined : string(args.run_id);
  const snapshot=tasks.supervision.snapshot(agent,id);
  const {item,revision}=snapshot;
  const current=workerActive(item) && (runId===undefined || item.runId===runId);
  const selection=()=>tasks.followUps.list(agent,id).filter(entry=>runId===undefined || entry.runId===runId);
  const queued=selection();
  if (!current && !queued.length) throw new Error("Task run unavailable");
  const review={kind:"workers",action:"interrupt",item,prompt:current ? snapshot.prompt : undefined,queued} as const;
  return {review,apply:()=>{
    verifyWorker(snapshot,tasks.supervision.snapshot(agent,id));
    verifyWorker(queued,selection());
    tasks.interrupt(agent,id,revision,current,queued.map(entry=>entry.runId));
    if (current) stopped?.(id);
    return {task_id:id,run_id:runId,status:"cancelled",queued_cancelled:queued.length};
  }};
}
