import type { Task, TaskMode, WorkerSummary } from "../contract/tasks";
import type { TaskStore } from "../storage/tasks";

type Running = {id:string; agent:string; controller:AbortController; waiting:boolean};
const manualBurst = 3;

export class TaskScheduler {
  private running = new Map<TaskMode,Running>();
  private consecutiveManual = 0;
  private preferPreparation = false;

  constructor(private queue:TaskStore) {}

  get busy() { return this.running.size>0; }

  waiting({id,runMode}:Task,waiting:boolean) {
    const run=this.running.get(runMode);
    if (run?.id===id) run.waiting=waiting;
  }

  waitBlocked(agent:string,item:WorkerSummary) {
    for (const [mode,run] of this.running) {
      if (!run.waiting) continue;
      if (run.id===item.id || item.status==="pending" && (mode==="manual" || run.agent===agent)) return true;
    }
    return false;
  }

  interrupt(id?:string) {
    for (const worker of this.running.values()) {
      if (id===undefined || worker.id===id) worker.controller.abort();
    }
  }

  next(automatic:boolean, calendar:boolean) {
    const manual = () => {
      if (this.running.has("manual")) return;
      const task = this.queue.claim({mode:"manual",excludeAgent:this.running.get("automatic")?.agent});
      if (task) return {task};
    };
    const background = () => {
      if (!automatic || this.running.has("automatic")) return;
      const excludeAgent = this.running.get("manual")?.agent;
      const slot = calendar && this.queue.preparations.next(excludeAgent);
      if (slot && this.preferPreparation) return {slot};
      const task = this.queue.claim({mode:"automatic",excludeAgent});
      if (task) return {task};
      if (slot) return {slot};
    };
    const next = this.consecutiveManual < manualBurst ? manual() ?? background() : background() ?? manual();
    if (!next && !this.busy && automatic) this.consecutiveManual=0;
    return next;
  }

  claimPreparation(id:string) {
    if (this.running.has("automatic")) return;
    return this.queue.claim({preparation:id,mode:"automatic",excludeAgent:this.running.get("manual")?.agent});
  }

  claimRequested(origin:string,agent:string,runId:string) {
    if (this.running.has("manual") || this.running.get("automatic")?.agent===agent) return;
    this.queue.followUps.promote({origin,agent,runId});
    return this.queue.supervision.claimRequested(origin,agent,runId);
  }

  begin({id,agent,runMode}:Task, preparation:boolean) {
    const controller=new AbortController();
    this.running.set(runMode,{id,agent,controller,waiting:false});
    if (runMode==="manual") this.consecutiveManual++;
    else {
      this.consecutiveManual=0;
      this.preferPreparation=!preparation;
    }
    return controller.signal;
  }

  end({runMode}:Task) {
    this.running.get(runMode)?.controller.abort();
    this.running.delete(runMode);
  }
}
