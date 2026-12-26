import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatOperation, ChatWork, NoticeWork, NoticeWorkPage, OperationPage, OperationStatus, OperationSummary } from "../contract/chat-work";
import type { ChatAttempt } from "./chat-attempts";

const pageSize=12;
const emptyNotice=`status='running' AND anchor IS NULL AND NOT EXISTS(
  SELECT 1 FROM chat_operations op WHERE op.attempt=chat_work.attempt)`;
type WorkEntry=Pick<ChatWork,"attempt"|"count"|"status"> & {anchor:number;question:number|null;started:number;finished:number|null};
type OperationRow=Pick<ChatOperation,"position"|"name"|"status"> & {summary:string|null};

export function startWork(db:Database,{thread,attempt}:ChatAttempt,position:number|null,started=Date.now()) {
  db.run<[string,string,number|null,number|null,number]>(`INSERT INTO chat_work(attempt,thread,question,anchor,started,status) VALUES(?,?,?,?,?,'running')`,
    [attempt,thread,position,position,started]);
}

export function finishWork(db:Database,{thread,attempt}:ChatAttempt,status:ChatWork["status"]) {
  db.run<[InputId<"thread">|null,string,string|null,number|null]>(`UPDATE chat_work SET status=?3,finished=?4,
    anchor=CASE WHEN ?3='answered' THEN (SELECT max(rowid) FROM messages WHERE thread=?1) ELSE anchor END
    WHERE thread=?1 AND attempt=?2 AND status='running'`,[thread,attempt,status,Date.now()]);
}

export function endNotice(db:Database,run:ChatAttempt,status:"failed"|"cancelled") {
  db.transaction(()=>{
    const empty=db.run<[InputId<"thread">,string]>(`DELETE FROM chat_work WHERE thread=? AND attempt=? AND ${emptyNotice}`,[run.thread,run.attempt]);
    if (!empty.changes) finishWork(db,run,status);
  })();
}

export function workByMessage(db:Database,thread:string,positions:number[]) {
  const grouped=new Map<number,ChatWork[]>();
  if (!positions.length) return grouped;
  const rows=db.query<WorkEntry, [InputId<"thread">,number,number]>(`SELECT anchor,attempt,question,started,finished,status,
    (SELECT count(*) FROM chat_operations op WHERE op.attempt=work.attempt) count
    FROM chat_work work WHERE thread=?1 AND anchor BETWEEN ?2 AND ?3 AND status!='running'
      AND (status='answered' OR EXISTS(SELECT 1 FROM chat_operations op WHERE op.attempt=work.attempt))
    ORDER BY anchor,rowid`).all(thread,positions[0],positions.at(-1)!);
  for (const {anchor,question,started,finished,attempt,status,count} of rows) {
    const work:ChatWork={attempt,status,count};
    if (question!==null && question>=positions[0] && finished!==null && finished>=started) work.duration=finished-started;
    const items=grouped.get(anchor) ?? [];
    items.push(work);
    grouped.set(anchor,items);
  }
  return grouped;
}

const fields=(value:unknown)=>!!value && typeof value==="object" && !Array.isArray(value) &&
  Object.values(value).every(item=>typeof item==="string" || typeof item==="boolean" || Number.isFinite(item));
const summaryFields:Record<keyof OperationSummary|"started",(value:unknown)=>boolean>={input:fields,output:fields,
  excerpt:value=>typeof value==="string",truncated:value=>typeof value==="boolean",started:Number.isFinite};

// Only known, well-typed fields are kept, so a malformed summary drops details without failing the page or replacing status.
function storedSummary(raw:string):OperationSummary & {started?:number} {
  try {
    const value=Object(JSON.parse(raw));
    return Object.fromEntries(Object.entries(summaryFields).filter(([key,valid])=>valid(value[key])).map(([key])=>[key,value[key]]));
  } catch { return {}; }
}

export class ChatWorkStore {
  constructor(private db:Database) {
    db.transaction(()=>{
      db.run(`DELETE FROM chat_work WHERE ${emptyNotice}`);
      db.run("UPDATE chat_work SET status='interrupted' WHERE status='running'");
    })();
  }

  notices(thread:string,before?:string):NoticeWorkPage {
    const cursor=before===undefined ? Number.MAX_SAFE_INTEGER : this.db.query<{position:number}, [InputId<"thread">,string]>(`SELECT rowid position FROM chat_work WHERE thread=? AND attempt=? AND anchor IS NULL AND status!='running'`).get(thread,before)?.position;
    if (!cursor) throw new Error("会話の読み込み位置が不正です。");
    const rows=this.db.query<NoticeWork, [InputId<"thread">,number]>(`SELECT attempt,started,status,
      (SELECT count(*) FROM chat_operations op WHERE op.attempt=work.attempt) count
      FROM chat_work work WHERE thread=? AND anchor IS NULL AND status!='running' AND rowid<?
      ORDER BY rowid DESC LIMIT ${pageSize+1}`).all(thread,cursor);
    const items=rows.slice(0,pageSize);
    return {items,next:rows.length>pageSize ? items.at(-1)!.attempt : undefined};
  }

  startOperation({thread,attempt}:ChatAttempt,name:string,input?:OperationSummary["input"]) {
    const started=Date.now();
    const saved=this.db.run<[string,string|null,InputId<"thread">,string]>(`INSERT INTO chat_operations(attempt,name,summary,status)
      SELECT attempt,?,?,'running' FROM chat_work WHERE thread=? AND attempt=? AND status='running'`,
      [name,JSON.stringify({input,started}),thread,attempt]);
    if (!saved.changes) return;
    const position=Number(saved.lastInsertRowid);
    return (status:Exclude<OperationStatus,"running">,summary?:OperationSummary)=>{
      return !!this.db.run<[string,string|null,number,InputId<"thread">,string]>(`UPDATE chat_operations SET status=?,summary=? WHERE position=? AND status='running'
        AND attempt IN (SELECT attempt FROM chat_work WHERE thread=? AND attempt=? AND status='running')`,
        [status,JSON.stringify({input,...summary,started}),position,thread,attempt]).changes;
    };
  }

  page(thread:string,attempt:string,before=Number.MAX_SAFE_INTEGER):OperationPage {
    if (!Number.isSafeInteger(before) || before<1) throw new Error("会話の読み込み位置が不正です。");
    const rows=this.db.query<OperationRow, [InputId<"thread">,string,number]>(`SELECT position,name,summary,
      CASE WHEN op.status='running' AND work.status!='running' THEN 'interrupted' ELSE op.status END status
      FROM chat_operations op JOIN chat_work work ON work.attempt=op.attempt
      WHERE work.thread=? AND op.attempt=? AND position<? ORDER BY position DESC LIMIT ${pageSize+1}`).all(thread,attempt,before);
    const items=rows.slice(0,pageSize).reverse().map(({summary,...item})=>({...item,...summary && storedSummary(summary)}));
    const newer=items.length && before!==Number.MAX_SAFE_INTEGER ? this.db.query<{position:number}, [string,number]>(`SELECT position FROM chat_operations WHERE attempt=? AND position>=? ORDER BY position LIMIT ${pageSize}`).all(attempt,before) : [];
    const last=newer.at(-1)?.position;
    return {items,before:rows.length>pageSize ? items[0].position : undefined,nextBefore:last && last+1};
  }
}
