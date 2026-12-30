import type { Database } from "bun:sqlite";
import type { HelperSummary } from "../contract/delegations";
import type { Task, WorkerPlacement, WorkerSummary } from "../contract/tasks";
import { resultThread } from "./task-replies";
import { searchWorkers } from "./worker-search";
import { workerRunId as runId } from "./worker-deliveries";

const summary = `t.id,${runId} AS runId,t.created,t.status,t.notice,t.resolution,t.thread,substr(coalesce(c.title,t.prompt),1,140) AS title`;
const visible = `FROM tasks t JOIN agents a ON a.id=t.agent LEFT JOIN threads c ON c.id=t.thread
  WHERE a.workspace=?1 AND t.agent=?2 AND (
    (t.thread IS NULL AND (NOT EXISTS(SELECT 1 FROM messages WHERE task=t.id AND role='assistant') OR ${resultThread} IS NOT NULL))
    OR (c.agent=t.agent AND c.archived=0 AND c.workspace=a.workspace))`;
const helpers=`FROM delegated_tasks d JOIN threads c ON d.parent=c.id AND d.agent=c.agent
  WHERE c.workspace=?1 AND d.agent=?2 AND d.parent=?3 AND c.archived=0`;
type Boundary={created:number;ordinal:number};
const pageSize = 12;
const resultSize = 24000;
type Snapshot = WorkerSummary & {revision:number; placement:WorkerPlacement; prompt:string; result:string|null};

export class Supervision {
  constructor(private db:Database, private workspace:string) {}

  open(agent:string,offset:number,limit:number) {
    return this.db.query<WorkerSummary, [string,string,number,number]>(`SELECT ${summary} ${visible}
      AND t.resolution IS NULL ORDER BY t.created DESC,t.rowid DESC LIMIT ?3 OFFSET ?4`).all(this.workspace,agent,limit,offset);
  }

  list(agent:string, before:string|null) {
    const rows = this.db.query<WorkerSummary, [string,string,string|null]>(`SELECT ${summary} ${visible}
      AND (?3 IS NULL OR (t.created,t.rowid)<(SELECT created,rowid FROM tasks WHERE id=?3 AND agent=?2))
      ORDER BY t.created DESC,t.rowid DESC LIMIT ${pageSize+1}`).all(this.workspace,agent,before);
    const items = rows.slice(0,pageSize);
    return {items,next:rows.length>pageSize ? items.at(-1)!.id : null};
  }

  listWithHelpers(agent:string,parent:string,cursor:string|null) {
    const [source,id,extra]=cursor?.split(":") ?? [];
    const fromHelper=source==="helper";
    let before:Boundary|null=null;
    if (cursor!==null) {
      if (!id || extra!==undefined || !fromHelper && source!=="worker") throw new Error("Invalid task cursor");
      before=fromHelper
        ? this.db.query<Boundary, [string,string,string,string]>(`SELECT d.created,d.rowid AS ordinal ${helpers} AND d.id=?4`).get(this.workspace,agent,parent,id)
        : this.db.query<Boundary, [string,string,string]>(`SELECT t.created,t.rowid AS ordinal ${visible} AND t.id=?3`).get(this.workspace,agent,id);
      if (!before) throw new Error("Task cursor unavailable");
    }
    const position=[before?.created ?? null,Number(fromHelper),before?.ordinal ?? null] as const;
    const children=this.db.query<HelperSummary, [string,string,string,number|null,number,number|null]>(`SELECT 'helper' AS kind,d.id,d.title,d.created,d.status
      ${helpers} AND (?4 IS NULL OR (d.created,1,d.rowid)<(?4,?5,?6)) ORDER BY d.created DESC,d.rowid DESC LIMIT ${pageSize+1}`)
      .all(this.workspace,agent,parent,...position);
    const workers=this.db.query<WorkerSummary, [string,string,number|null,number,number|null]>(`SELECT ${summary} ${visible}
      AND (?3 IS NULL OR (t.created,0,t.rowid)<(?3,?4,?5)) ORDER BY t.created DESC,t.rowid DESC LIMIT ${pageSize+1}`)
      .all(this.workspace,agent,...position);
    const rows=[...children,...workers].sort((left,right)=>right.created-left.created);
    const items=rows.slice(0,pageSize);
    const last=items.at(-1);
    const next=last && rows.length>pageSize ? `${"kind" in last ? "helper" : "worker"}:${last.id}` : null;
    return {items,next};
  }

  search(agent:string,query:string,before:string|null,signal:AbortSignal) {
    return searchWorkers(this.db,cursor=>this.list(agent,cursor),query,before,pageSize,signal);
  }

  checkPage(agent:string,items:WorkerSummary[]) {
    const current=this.db.query<WorkerSummary, [string,string,string]>(`SELECT ${summary} ${visible} AND t.id=?3`);
    for (const item of items) {
      if (JSON.stringify(current.get(this.workspace,agent,item.id))!==JSON.stringify(item)) throw new Error("Task changed");
    }
  }

  run(agent:string, target:{id:string}|{thread:string}, expected?:string) {
    const byTask="id" in target;
    const item=this.db.query<WorkerSummary, [string,string,string]>(`SELECT ${summary} ${visible}
      AND ${byTask ? "t.id" : "t.thread"}=?3`).get(this.workspace,agent,byTask ? target.id : target.thread);
    if (!item) throw new Error("Task run unavailable");
    if (expected!==undefined && item.runId!==expected) {
      const queued=this.db.query<{created:number}, [string,string]>("SELECT created FROM worker_queue WHERE task=? AND runId=?").get(item.id,expected);
      if (!queued) throw new Error("Task run unavailable");
      return {...item,runId:expected,created:queued.created,status:"pending" as const,notice:"report" as const};
    }
    return item;
  }

  claimRequested(origin:string,agent:string,expected:string) {
    return this.db.query<Task, [string,string,string,string]>(`UPDATE tasks SET status='running',revision=revision+1,error=''
      WHERE id=(SELECT t.id ${visible} AND a.paused=0 AND t.status='pending' AND t.runMode='manual'
        AND ${runId}=?3 AND EXISTS(SELECT 1 FROM worker_dispatches d WHERE d.task=t.id AND d.runId=?3 AND d.origin=?4)
        AND NOT EXISTS(SELECT 1 FROM held_tasks WHERE task=t.id)) RETURNING *`).get(this.workspace,agent,expected,origin);
  }

  target(agent:string,thread:string) {
    const row=this.db.query<WorkerSummary & {revision:number; placement:WorkerPlacement; last:number|null; name:string}, [string,string,string]>(`SELECT ${summary},t.revision,t.placement,c.title AS name,(SELECT max(rowid) FROM messages WHERE thread=c.id) AS "last"
       ${visible} AND c.id=?3 AND NOT EXISTS(SELECT 1 FROM chat_attempts WHERE thread=c.id AND status='running')`)
      .get(this.workspace,agent,thread);
    if (!row) throw new Error("Task unavailable");
    const {revision,placement,last,name,...item}=row;
    return {item,revision,placement,last,name};
  }

  snapshot(agent:string, id:string, offset=0) {
    const row = this.db.query<Snapshot, [string,string,string,number]>(`SELECT ${summary},t.revision,t.placement,t.prompt,
      CASE WHEN t.status='completed' THEN (SELECT substr(body,?4+1,${resultSize+1}) FROM messages
        WHERE thread=${resultThread} AND task=t.id AND role='assistant' ORDER BY rowid DESC LIMIT 1) END AS result
      ${visible} AND t.id=?3`).get(this.workspace,agent,id,offset);
    if (!row) throw new Error("Task unavailable");
    const {revision,placement,prompt,result,...item} = row;
    const characters = Array.from(result ?? "");
    const more = characters.length > resultSize;
    return {revision,placement,item,prompt,result:characters.slice(0,resultSize).join(""),more};
  }

  links(agent:string, origin:string) {
    return this.db.query<WorkerSummary, [string,string,string]>(`SELECT ${summary} ${visible}
      AND t.id IN (SELECT task FROM worker_dispatches WHERE origin=?3) ORDER BY t.created DESC,t.rowid DESC LIMIT 5`)
      .all(this.workspace,agent,origin);
  }

  tracks(id:string) {
    return !!this.db.query<{"1":number}, [string]>("SELECT 1 FROM worker_dispatches WHERE task=?").get(id);
  }

}
