import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { Thread, ThreadMark } from "../contract/assistant";
import { workerSettled, type ResolutionChange, type TaskRequests, type WorkerThread } from "../contract/tasks";

type Scope = [string, string | null, string | null];
type Row = Pick<Thread,"id"|"title"|"archived"|"settled"|"updated"> & Omit<WorkerThread,"id"> & {
  task:string|null; last:number|null; lastReplyAt:number|null; sending:number; unreadReply:string|null; hasHelpers:number;
};

const threadQuery=`SELECT c.id,c.title,c.updated,c.archived,c.settled,t.id AS task,t.revision,t.status,t.placement,t.notice,t.seen,t.resolution,
      (SELECT max(rowid) FROM messages WHERE thread=c.id) AS "last",
      (SELECT created FROM messages WHERE thread=c.id AND role='assistant' ORDER BY rowid DESC LIMIT 1) AS lastReplyAt,
      (SELECT unread_reply FROM messages WHERE thread=c.id AND unread_reply IS NOT NULL) AS unreadReply,
      EXISTS(SELECT 1 FROM delegated_tasks d WHERE d.parent=c.id AND d.agent IS c.agent) AS hasHelpers,
      EXISTS(SELECT 1 FROM chat_attempts WHERE thread=c.id AND status='running') AS sending
    FROM threads c LEFT JOIN tasks t ON t.thread=c.id AND t.agent=c.agent
    WHERE c.workspace=? AND c.meeting IS ? AND c.agent IS ?`;

function asThread({id,title,updated,archived,settled,last,lastReplyAt,unreadReply,hasHelpers,sending,task,seen,...fields}:Row):Thread {
  const worker=task ? {...fields,id:task,seen:!!seen} : undefined;
  const activity=sending || worker?.status==="running" ? "running" : worker?.status==="pending" ? "pending" : undefined;
  return {id,title,updated,archived:!!archived,last:last ?? undefined,unreadReply:unreadReply ?? undefined,
    worker,activity,lastReplyAt:lastReplyAt ?? undefined,hasHelpers:hasHelpers ? true : undefined,settled:worker ? workerSettled(worker) : !!settled};
}

export function listThreads(db: Database, scope: Scope): Thread[] {
  return db.query<Row, [string,InputId<"meeting">|null,string|null]>(`${threadQuery} ORDER BY max(c.updated,c.restored) DESC,c.restored DESC,c.rowid DESC`)
    .all(...scope).map(asThread);
}

export function readThread(db:Database,scope:Scope,id:string) {
  const row=db.query<Row, [string,InputId<"meeting">|null,string|null,string]>(`${threadQuery} AND c.id=?`).get(...scope,id);
  return row ? asThread(row) : undefined;
}

export function placeThreads(db:Database,scope:Scope,marks:ThreadMark[],settled:boolean,blocked:Set<string>) {
  if (typeof settled!=="boolean" || !Array.isArray(marks) || !marks.length || new Set(marks.map(mark=>mark.id)).size!==marks.length) {
    throw new Error("会話を選択し直してください。");
  }
  return db.transaction(()=>{
    const moved:string[]=[];
    for (const mark of marks) {
      const row=readThread(db,scope,mark.id);
      if (!row || row.archived) throw new Error("会話を選択し直してください。");
      if (blocked.has(row.id) || row.activity || row.settled===settled) continue;
      if (row.last!==mark.last || row.worker?.revision!==mark.worker?.revision || row.worker?.placement!==mark.worker?.placement) {
        throw new Error("会話が更新されました。選択し直してください。");
      }
      if (row.worker) moveWorker(db,scope[0],{...row.worker,agent:scope[2]!,settled});
      else db.run<[number,number,string]>("UPDATE threads SET settled=?,restored=? WHERE id=?",[Number(settled),settled ? 0 : Date.now(),row.id]);
      moved.push(row.id);
    }
    return moved;
  })();
}

const newPlacement = `CASE WHEN ?=0 THEN 'continued' WHEN status IN ('pending','running') THEN 'settling' ELSE 'settled' END`;
const idle = `NOT EXISTS(SELECT 1 FROM chat_attempts WHERE thread=tasks.thread AND status='running')`;

export function moveWorker(db: Database, workspace: string, input: TaskRequests["moveWorker"]["params"]) {
  const {agent, id, revision, placement, settled} = input;
  if (typeof settled !== "boolean" || !db.run<[number,string,string,number,string,string]>(`UPDATE tasks SET placement=${newPlacement}
    WHERE id=? AND agent=? AND revision=? AND placement=? AND EXISTS (
      SELECT 1 FROM threads WHERE workspace=? AND id=tasks.thread AND agent=tasks.agent AND archived=0)
      AND ${idle}`,
    [Number(settled), id, agent, revision, placement, workspace]).changes) {
    throw new Error("タスクの状態が変わりました。受信箱を開き直してください。");
  }
  db.run<[number,string]>("UPDATE threads SET restored=? WHERE id=(SELECT thread FROM tasks WHERE id=?)",[settled ? 0 : Date.now(),id]);
}

export function resolveTask(db:Database,workspace:string,change:ResolutionChange) {
  const {agent,id,status,placement,revision,expected,resolution}=change;
  if (resolution!==null && resolution!=="done" && resolution!=="dismissed" || (expected===null)===(resolution===null)) {
    throw new Error("タスクの種類と操作を確認してください。");
  }
  db.transaction(()=>{
    const row=db.query<{thread:InputId<"thread">|null}, [string|null,number,string,string,number,string,string,string|null,string]>(`UPDATE tasks SET resolution=?,placement=${newPlacement}
      WHERE id=? AND agent=? AND revision=? AND status=? AND placement=? AND resolution IS ? AND ${idle}
      AND EXISTS (SELECT 1 FROM agents WHERE id=tasks.agent AND workspace=?) RETURNING thread`)
      .get(resolution,Number(resolution!==null),id,agent,revision,status,placement,expected,workspace);
    if (!row) throw new Error("タスクの状態が変わりました。受信箱を開き直してください。");
    if (row.thread) db.run<[number,string,string,string]>("UPDATE threads SET restored=? WHERE id=? AND workspace=? AND agent=?",
      [resolution===null ? Date.now() : 0,row.thread,workspace,agent]);
  })();
}

export function continueThread(db: Database, thread: string) {
  db.run<[InputId<"thread">]>("UPDATE tasks SET placement='continued' WHERE thread=?", [thread]);
  db.run<[string]>("UPDATE threads SET settled=0,restored=0 WHERE id=?",[thread]);
}
