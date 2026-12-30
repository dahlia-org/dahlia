import type { Database } from "bun:sqlite";
import type { TaskSignal } from "../contract/inbox-items";
import type { ManualDestination, QueuedRequest } from "../contract/tasks";
import type { InboxSignals } from "./inbox-signals";
import { linkSignals } from "./signal-tasks";
import type { TaskModels } from "./task-models";
import type { AssistantStore } from "./assistant";
import { resultThread, validatePrompt } from "./task-replies";

type Entry=ManualDestination & {thread:string|null;originalPrompt:string;task:string;agent:string;runId:string;prompt:string;created:number;events:string|null};
type Input={id:string;agent:string;revision:number;prompt:string;destination:ManualDestination;events?:TaskSignal[]};

export class WorkerQueue {
  constructor(private db:Database, private workspace:string, private models:TaskModels, private signals:InboxSignals, private assistant:AssistantStore) {}

  has(agent:string,id:string) {
    return !!this.db.query<{"1":number}, [string,string,string]>(`SELECT 1 FROM worker_queue q JOIN tasks t ON t.id=q.task JOIN agents a ON a.id=t.agent
      WHERE a.workspace=? AND t.agent=? AND t.id=? LIMIT 1`).get(this.workspace,agent,id);
  }

  list(agent:string,id:string) {
    return this.db.query<QueuedRequest, [string,string,string]>(`SELECT q.runId,
      CASE WHEN length(q.prompt)>240 THEN substr(q.prompt,1,240)||'…' ELSE q.prompt END AS preview,q.provider,q.model,q.created
      FROM worker_queue q JOIN tasks t ON t.id=q.task JOIN agents a ON a.id=t.agent
      WHERE a.workspace=? AND t.agent=? AND t.id=? ORDER BY q.rowid`).all(this.workspace,agent,id);
  }

  add({id,agent,revision,prompt,destination,events}:Input) {
    validatePrompt(prompt);
    return this.db.transaction(()=>{
      this.models.verifyManual(destination);
      const runId=crypto.randomUUID();
      const data=events ? this.signals.take(agent,events) : null;
      const inserted=this.db.run<[string,string,number,string,string,string,string|null,string,string,string,number]>(`INSERT INTO worker_queue(runId,task,prompt,created,provider,model,connection,events)
        SELECT ?,t.id,?,?,?,?,?,? FROM tasks t JOIN agents a ON a.id=t.agent
        WHERE a.workspace=? AND a.paused=0 AND t.agent=? AND t.id=? AND t.revision=?
        AND (t.status IN ('running','pending') OR (t.status='completed' AND t.notice IN ('report','dismissed')
          AND EXISTS(SELECT 1 FROM worker_queue WHERE task=t.id)))
        AND (t.thread IS NULL OR EXISTS(SELECT 1 FROM threads c WHERE c.id=t.thread AND c.agent=t.agent AND c.workspace=a.workspace AND c.archived=0))
        AND NOT EXISTS(SELECT 1 FROM held_tasks WHERE task=t.id)
        AND (SELECT count(*) FROM worker_queue WHERE task=t.id)<12`,
        [runId,prompt,Date.now(),destination.provider,destination.model,destination.connection,data,this.workspace,agent,id,revision]);
      if (!inserted.changes) throw new Error("Task unavailable or queue full");
      if (events) linkSignals(this.db,id,events,runId);
      this.db.run<[string]>(`UPDATE tasks SET placement=CASE WHEN resolution IS NOT NULL THEN 'active' ELSE placement END,
        resolution=NULL WHERE id=?`,[id]);
      return {id,runId};
    })();
  }

  cancel(agent:string,id:string,runId:string) {
    const result=this.db.run<[string,string,string,string]>(`DELETE FROM worker_queue WHERE runId=? AND task=? AND EXISTS(
      SELECT 1 FROM tasks t JOIN agents a ON a.id=t.agent WHERE t.id=worker_queue.task AND a.workspace=? AND t.agent=?)`,
      [runId,id,this.workspace,agent]);
    if (!result.changes) throw new Error("タスクの状態が変わりました。受信箱を開き直してください。");
  }

  continueHome(task:{agent:string;id:string;prompt:string}) {
    // A manual follow-up gets only this run's exchange, independent of the schedule and Home.
    const target={id:task.agent,scope:"agent" as const};
    const body=this.db.query<{body:string},[string]>(`SELECT m.body FROM tasks t JOIN messages m ON m.task=t.id
      WHERE t.id=? AND m.thread=${resultThread} AND m.role='assistant' ORDER BY m.rowid DESC LIMIT 1`).get(task.id);
    if (!body) throw new Error("タスクの回答を確認してください。");
    const source={task:task.id};
    const thread=this.assistant.append(target,undefined,"user",task.prompt,source);
    this.assistant.append(target,thread,"assistant",body.body,source);
    this.db.run<[string,string]>("UPDATE tasks SET thread=? WHERE id=?",[thread,task.id]);
  }

  promote(requested?:{origin:string;agent:string;runId:string}) {
    return this.db.transaction(()=>{
      const entry=this.db.query<Entry, [string,string|null,string|null,string|null]>(`SELECT q.*,t.agent,t.thread,t.prompt AS originalPrompt FROM worker_queue q
        JOIN tasks t ON t.id=q.task JOIN agents a ON a.id=t.agent JOIN threads c ON c.id=${resultThread} AND c.agent=t.agent
        WHERE a.workspace=?1 AND c.workspace=a.workspace AND a.paused=0 AND c.archived=0
        AND t.status='completed' AND t.notice IN ('report','dismissed')
        AND NOT EXISTS(SELECT 1 FROM chat_attempts WHERE thread=c.id AND status='running')
        AND NOT EXISTS(SELECT 1 FROM worker_queue earlier WHERE earlier.task=q.task AND earlier.rowid<q.rowid)
        AND (?2 IS NULL OR (q.runId=?2 AND t.agent=?3 AND EXISTS(
          SELECT 1 FROM worker_dispatches d WHERE d.task=t.id AND d.runId=q.runId AND d.origin=?4)))
        ORDER BY q.rowid LIMIT 1`).get(this.workspace,requested?.runId ?? null,requested?.agent ?? null,requested?.origin ?? null);
      if (!entry) return false;
      if (!entry.thread) this.continueHome({id:entry.task,agent:entry.agent,prompt:entry.originalPrompt});
      this.db.run<[string|null,string,number,string]>(`UPDATE tasks SET status='pending',runMode='manual',runNumber=runNumber+1,runToken=?,prompt=?,created=?,
        notice='report',seen=0,revision=revision+1,error='',searchGrant=NULL,
        placement=CASE WHEN resolution IS NOT NULL THEN 'settling' WHEN placement='continued' THEN placement ELSE 'active' END WHERE id=?`,
        [entry.runId,entry.prompt,entry.created,entry.task]);
      this.models.pinQueued(entry.task,entry);
      if (entry.events) {
        this.signals.attachToRun(entry.agent,entry.task,entry.events);
        this.db.run<[string,string]>("UPDATE signal_tasks SET queued=NULL WHERE task=? AND queued=?",[entry.task,entry.runId]);
      }
      this.cancel(entry.agent,entry.task,entry.runId);
      return true;
    })();
  }
}
