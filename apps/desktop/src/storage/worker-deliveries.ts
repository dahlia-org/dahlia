import type { Database } from "bun:sqlite";
import type { Task } from "../contract/tasks";
import { requireRunBudget } from "./run-budget";

export const workerRunId="coalesce(t.runToken,t.id||':'||t.runNumber)";
export type Dispatch={origin:string; attempt:string; request:string; signature:string};
type Receipt={task:string; signature:string; runId:string|null; steerState:string|null};

export class WorkerDeliveries {
  constructor(private db:Database,private workspace:string) {}

  source(task:Task) {
    if (task.runMode!=="manual") return;
    return this.db.query<{origin:string;runId:string}, [string,string,string,number]>(`SELECT d.origin,d.runId
      FROM tasks t JOIN worker_dispatches d ON d.task=t.id AND d.runId=${workerRunId} AND d.steerState IS NULL
      JOIN threads c ON c.id=d.origin AND c.agent=t.agent
      WHERE c.workspace=? AND t.agent=? AND t.id=? AND t.revision=? AND t.status='running'`)
      .get(this.workspace,task.agent,task.id,task.revision) ?? undefined;
  }

  receipt({origin,attempt,request,signature}:Dispatch) {
    const prior=this.db.query<Receipt, [string,string]>(`SELECT task,signature,runId,steerState FROM worker_dispatches
      WHERE origin=? AND request=?`).get(origin,`${attempt}:${request}`);
    if (!prior) return;
    if (prior.signature!==signature) throw new Error("Request ID already used");
    if (prior.steerState && prior.steerState!=="consumed") throw new Error("Delivery unconfirmed. Do not resend.");
    return {task_id:prior.task,run_id:prior.runId,delivery:"duplicate"};
  }

  private available(input:Dispatch) {
    const prior=this.receipt(input);
    if (prior) return prior;
    if (this.db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM delegated_tasks WHERE parent=? AND attempt=? AND request=?").get(input.origin,input.attempt,input.request)) {
      throw new Error("Request ID already used");
    }
  }

  dispatch(input:Dispatch,apply:()=>string|{id:string;runId:string}) {
    const {origin,attempt,signature}=input;
    return this.db.transaction(()=>{
      const prior=this.available(input);
      if (prior) return prior;
      requireRunBudget(this.db,origin,attempt);
      const result=apply();
      const {id,runId}=typeof result==="string" ? {id:result,runId:null} : result;
      const receipt=this.db.query<{runId:string}, [string,string,string,string|null,string]>(`INSERT INTO worker_dispatches(origin,request,signature,task,runId)
        SELECT ?,?,?,t.id,coalesce(?,${workerRunId}) FROM tasks t WHERE t.id=? RETURNING runId`).get(origin,`${attempt}:${input.request}`,signature,runId,id);
      if (!receipt) throw new Error("Task unavailable");
      return {task_id:id,run_id:receipt.runId,delivery:"queued"};
    })();
  }

  reserve(task:Task,input:Dispatch,prompt:string) {
    const {origin,attempt,request,signature}=input;
    const key=`${attempt}:${request}`;
    return this.db.transaction(()=>{
      const prior=this.available(input);
      if (prior) return {prior};
      const source=this.source(task);
      if (source?.origin!==origin) throw new Error("Task run unavailable");
      const {runId}=source;
      this.db.run<[string,string,string,string|null,string|null,string]>(`INSERT INTO worker_dispatches(origin,request,signature,task,runId,steerState,steerText)
        SELECT ?,?,?,id,?,CASE WHEN resolution IS NULL THEN 'sending' ELSE 'reopening' END,? FROM tasks WHERE id=?`,
        [origin,key,signature,runId,prompt,task.id]);
      const consumed=this.db.transaction(()=>{
        const pending=this.db.query<{steerState:string}, [string,string]>(`SELECT steerState FROM worker_dispatches
          WHERE origin=? AND request=? AND steerState IN ('sending','reopening')`).get(origin,key);
        if (!pending) throw new Error("Delivery unavailable");
        this.db.run<[string,string]>("UPDATE worker_dispatches SET steerState='consumed' WHERE origin=? AND request=?",[origin,key]);
        if (pending.steerState==="reopening") this.db.run<[string,number]>(`UPDATE tasks SET resolution=NULL,placement='active'
          WHERE id=? AND revision=? AND status='running'`,[task.id,task.revision]);
      });
      const decline=()=>this.db.run<[string,string]>(`DELETE FROM worker_dispatches WHERE origin=? AND request=? AND steerState IN ('sending','reopening')`,[origin,key]);
      return {consumed,decline,runId};
    })();
  }

  additions(task:Task) {
    return this.db.query<{body:string}, [string,number]>(`SELECT d.steerText AS body FROM worker_dispatches d
      JOIN tasks t ON d.task=t.id AND d.runId=${workerRunId}
      WHERE t.id=? AND t.revision=? AND d.steerState='consumed' AND d.steerText IS NOT NULL ORDER BY d.rowid`).all(task.id,task.revision);
  }
}
