import type { Database } from "bun:sqlite";
import type { ChatOperation, ChatWork, NoticeWork, NoticeWorkPage, OperationPage, OperationStatus, OperationSummary } from "../contract/chat-work";
import type { ChatAttempt } from "./chat-attempts";

const pageSize=12;
const emptyNotice=`status='running' AND anchor IS NULL AND NOT EXISTS(
  SELECT 1 FROM chat_operations op WHERE op.attempt=chat_work.attempt)`;
type WorkEntry=Pick<ChatWork,"attempt"|"count"|"status"> & {anchor:number;question:number|null;started:number;finished:number|null};
type OperationRow=Pick<ChatOperation,"position"|"name"|"status"> & {summary:string|null};

export function migrateChatWork(db:Database) {
  db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS chat_work(
      attempt TEXT PRIMARY KEY NOT NULL, thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
      question INTEGER, anchor INTEGER, started INTEGER NOT NULL, finished INTEGER,
      status TEXT NOT NULL CHECK(status IN ('running','answered','failed','cancelled','interrupted'))
    );
    CREATE INDEX IF NOT EXISTS chat_work_by_message ON chat_work(thread,anchor);
    CREATE INDEX IF NOT EXISTS chat_work_running ON chat_work(thread) WHERE status='running';
    CREATE TABLE IF NOT EXISTS chat_operations(
      position INTEGER PRIMARY KEY, attempt TEXT NOT NULL REFERENCES chat_work(attempt) ON DELETE CASCADE,
      name TEXT NOT NULL, summary TEXT,
      status TEXT NOT NULL CHECK(status IN ('running','completed','failed','declined','interrupted'))
    );
    CREATE INDEX IF NOT EXISTS operations_by_attempt ON chat_operations(attempt,position);
    PRAGMA user_version=70`))();
}

export function startWork(db:Database,{thread,attempt}:ChatAttempt,position:number|null,started=Date.now()) {
  db.run(`INSERT INTO chat_work(attempt,thread,question,anchor,started,status) VALUES(?,?,?,?,?,'running')`,
    [attempt,thread,position,position,started]);
}

export function finishWork(db:Database,{thread,attempt}:ChatAttempt,status:ChatWork["status"]) {
  db.run(`UPDATE chat_work SET status=?3,finished=?4,
    anchor=CASE WHEN ?3='answered' THEN (SELECT max(rowid) FROM messages WHERE thread=?1) ELSE anchor END
    WHERE thread=?1 AND attempt=?2 AND status='running'`,[thread,attempt,status,Date.now()]);
}

export function endNotice(db:Database,run:ChatAttempt,status:"failed"|"cancelled") {
  db.transaction(()=>{
    const empty=db.run(`DELETE FROM chat_work WHERE thread=? AND attempt=? AND ${emptyNotice}`,[run.thread,run.attempt]);
    if (!empty.changes) finishWork(db,run,status);
  })();
}

export function workByMessage(db:Database,thread:string,positions:number[]) {
  const grouped=new Map<number,ChatWork[]>();
  if (!positions.length) return grouped;
  const rows=db.query<WorkEntry,[string,number,number]>(`SELECT anchor,attempt,question,started,finished,status,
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

export class ChatWorkStore {
  constructor(private db:Database) {
    db.transaction(()=>db.exec(`DELETE FROM chat_work WHERE ${emptyNotice};
      UPDATE chat_work SET status='interrupted' WHERE status='running'`))();
  }

  notices(thread:string,before?:string):NoticeWorkPage {
    const cursor=before===undefined ? Number.MAX_SAFE_INTEGER : this.db.query<{position:number},[string,string]>(
      `SELECT rowid position FROM chat_work WHERE thread=? AND attempt=? AND anchor IS NULL AND status!='running'`).get(thread,before)?.position;
    if (!cursor) throw new Error("会話の読み込み位置が不正です。");
    const rows=this.db.query<NoticeWork,[string,number]>(`SELECT attempt,started,status,
      (SELECT count(*) FROM chat_operations op WHERE op.attempt=work.attempt) count
      FROM chat_work work WHERE thread=? AND anchor IS NULL AND status!='running' AND rowid<?
      ORDER BY rowid DESC LIMIT ${pageSize+1}`).all(thread,cursor);
    const items=rows.slice(0,pageSize);
    return {items,next:rows.length>pageSize ? items.at(-1)!.attempt : undefined};
  }

  startOperation({thread,attempt}:ChatAttempt,name:string,input?:OperationSummary["input"]) {
    const started=Date.now();
    const saved=this.db.run(`INSERT INTO chat_operations(attempt,name,summary,status)
      SELECT attempt,?,?,'running' FROM chat_work WHERE thread=? AND attempt=? AND status='running'`,
      [name,JSON.stringify({input,started}),thread,attempt]);
    if (!saved.changes) return;
    const position=Number(saved.lastInsertRowid);
    return (status:Exclude<OperationStatus,"running">,summary?:OperationSummary)=>{
      return !!this.db.run(`UPDATE chat_operations SET status=?,summary=? WHERE position=? AND status='running'
        AND attempt IN (SELECT attempt FROM chat_work WHERE thread=? AND attempt=? AND status='running')`,
        [status,JSON.stringify({input,...summary,started}),position,thread,attempt]).changes;
    };
  }

  page(thread:string,attempt:string,before=Number.MAX_SAFE_INTEGER):OperationPage {
    if (!Number.isSafeInteger(before) || before<1) throw new Error("会話の読み込み位置が不正です。");
    const rows=this.db.query<OperationRow,[string,string,number]>(`SELECT position,name,summary,
      CASE WHEN op.status='running' AND work.status!='running' THEN 'interrupted' ELSE op.status END status
      FROM chat_operations op JOIN chat_work work ON work.attempt=op.attempt
      WHERE work.thread=? AND op.attempt=? AND position<? ORDER BY position DESC LIMIT ${pageSize+1}`).all(thread,attempt,before);
    const items=rows.slice(0,pageSize).reverse().map(({summary,...item})=>({...item,...summary && JSON.parse(summary)}));
    const newer=items.length && before!==Number.MAX_SAFE_INTEGER ? this.db.query<{position:number},[string,number]>(
      `SELECT position FROM chat_operations WHERE attempt=? AND position>=? ORDER BY position LIMIT ${pageSize}`).all(attempt,before) : [];
    const last=newer.at(-1)?.position;
    return {items,before:rows.length>pageSize ? items[0].position : undefined,nextBefore:last && last+1};
  }
}
