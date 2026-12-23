import type { ModelChoice, RegisterSteering, Steer } from "../contract/provider";
import type { Task, WorkerSummary } from "../contract/tasks";
import type { Dispatch, WorkerDeliveries } from "../storage/worker-deliveries";

type Channel={destination:ModelChoice;submit:(input:Dispatch,prompt:string)=>Promise<object>};
export type WorkerChannel=(origin:string,agent:string,item:WorkerSummary)=>Channel|undefined;

export class WorkerSteering {
  private active=new Map<string,{origin:string;agent:string;channel:Channel}>();

  constructor(private deliveries:WorkerDeliveries) {}

  lookup:WorkerChannel=(origin,agent,item)=>{
    const live=this.active.get(item.runId);
    if (item.status==="running" && live?.origin===origin && live.agent===agent) return live.channel;
  };

  register(task:Task,destination:ModelChoice,signal:AbortSignal,verify:()=>void):RegisterSteering|undefined {
    const source=this.deliveries.source(task);
    if (!source) return;
    const {origin,runId}=source;
    return (send:Steer)=>{
      if (signal.aborted) return;
      let busy=false;
      const channel:Channel={destination,submit:async(input,prompt)=>{
        if (busy || signal.aborted || this.active.get(runId)?.channel!==channel) throw new Error("Task run unavailable");
        verify();
        const reservation=this.deliveries.reserve(task,input,prompt);
        if (reservation.prior) return reservation.prior;
        busy=true;
        let consumed=false;
        try {
          const accepted=await send({prompt:JSON.stringify({source:"agent_follow_up",request:prompt})},()=>{
            reservation.consumed();
            consumed=true;
          });
          if (consumed) return {task_id:task.id,run_id:runId,delivery:"steered"};
          if (!accepted) {
            reservation.decline();
            throw new Error("Worker did not accept the input. Ask before queuing a new run.");
          }
          throw new Error("Delivery unconfirmed. Do not resend.");
        } finally { busy=false; }
      }};
      this.active.set(runId,{origin,agent:task.agent,channel});
      signal.addEventListener("abort",()=>{
        if (this.active.get(runId)?.channel===channel) this.active.delete(runId);
      },{once:true});
    };
  }
}
