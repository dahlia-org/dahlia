import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ThreadState, ThreadSummary } from "../contract/thread-review";
import { visibleThreads, type ConversationSearch } from "./chat-search";
import { threadMessages, type ReadWindow } from "./thread-messages";

type Filter={query?:string; statuses?:ThreadState[]; helpers:boolean; offset:number; limit:number};
type Row=Omit<ThreadSummary,"owner"> & {owner:string|null};
type Receipt="sending"|"accepted"|"declined"|"unknown";
type PriorRequest={destination:string|null;signature:string;run_id:string|null;receipt:Receipt};
export type RequestKey={parent:string;attempt:string;request:string};
const unresolved={sending:"Delivery in progress",declined:"Delivery declined",unknown:"Delivery unconfirmed"} as const;
const directory=`WITH visible AS (${visibleThreads} AND t.archived=0 AND t.id<>?2), entries AS (
  SELECT v.thread AS id,v.title,v.updated,v.label AS owner,
    CASE WHEN v.agent IS NOT NULL THEN 'agent' WHEN v.meeting IS NOT NULL THEN 'meeting' ELSE 'personal' END AS source,
    CASE WHEN v.thread IN (SELECT value FROM json_each(?3)) THEN 'waitingForUser'
      WHEN a.status='running' OR job.status='running' THEN 'running' WHEN job.status='pending' OR EXISTS(
        SELECT 1 FROM thread_runs r WHERE r.destination=v.thread AND r.status='queued') THEN 'queued'
      WHEN a.status='failed' OR job.status='failed' THEN 'failed' WHEN a.status='interrupted' THEN 'interrupted' ELSE 'idle' END AS status
  FROM visible v LEFT JOIN chat_attempts a ON a.thread=v.thread LEFT JOIN tasks job ON job.rowid=(
    SELECT max(rowid) FROM tasks WHERE thread=v.thread)
  UNION ALL SELECT id,title,created,NULL,'helper',CASE WHEN status IN ('completed','cancelled') THEN 'idle' ELSE status END
    FROM delegated_tasks WHERE ?4 AND parent=?2
) SELECT * FROM entries`;

function summary({owner,...item}:Row):ThreadSummary {
  return owner ? {...item,owner} : item;
}

export class ThreadDirectory {
  constructor(private db:Database,private workspace:string,private search:ConversationSearch) {}

  requireCaller(parent:string,attempt:string) {
    const current=this.db.query<{"1":number}, [string,InputId<"thread">,string]>(`SELECT 1 FROM (${visibleThreads}) v JOIN chat_attempts a ON a.thread=v.thread
      WHERE v.thread=?2 AND v.archived=0 AND v.agent IS NULL AND a.attempt=?3 AND a.status='running'`)
      .get(this.workspace,parent,attempt);
    if (!current) throw new Error("Conversation changed");
  }

  list(parent:string,waiting:string[],filter:Filter) {
    const {query,statuses,helpers,limit,offset}=filter;
    const rows=this.db.query<Row, [string,string,string,number,string|null,string|null,number,number]>(`${directory}
      WHERE (?5 IS NULL OR instr(lower(title),lower(?5))>0) AND (?6 IS NULL OR status IN (SELECT value FROM json_each(?6)))
      ORDER BY updated DESC,id DESC LIMIT ?7 OFFSET ?8`).all(this.workspace,parent,JSON.stringify(waiting),Number(helpers),
        query ?? null,statuses ? JSON.stringify(statuses) : null,limit+1,offset);
    return {items:rows.slice(0,limit).map(summary),more:rows.length>limit};
  }

  async find(parent:string,waiting:()=>string[],query:string,offset:number,limit:number,signal:AbortSignal) {
    const page=await this.search.search({query,offset},undefined,signal,parent);
    const ids=page.items.slice(0,limit).map(item=>item.thread);
    const rows=this.db.query<Row, [string,string,string,number,string]>(`${directory} WHERE id IN (SELECT value FROM json_each(?5))`)
      .all(this.workspace,parent,JSON.stringify(waiting()),0,JSON.stringify(ids));
    const visible=new Map(rows.map(row=>[row.id,summary(row)]));
    return {items:ids.flatMap(id=>visible.get(id) ?? []),more:page.more || page.items.length>limit};
  }

  describe(parent:string,waiting:string[],id:string) {
    const row=this.db.query<Row, [string,string,string,number,string]>(`${directory} WHERE id=?5`)
      .get(this.workspace,parent,JSON.stringify(waiting),0,id);
    if (!row) throw new Error("Thread unavailable");
    return summary(row);
  }

  read(parent:string,waiting:string[],id:string,window:ReadWindow) {
    const item=this.describe(parent,waiting,id);
    return {item,...threadMessages(this.db,id,window)};
  }

  create(parent:string,attempt:string,request:string,title:string) {
    return this.reserve(parent,attempt,request,["create",title],()=>({thread:this.empty(title)}));
  }

  empty(title:string) {
    const thread=crypto.randomUUID();
    this.db.run<[string,string,string,number]>("INSERT INTO threads(id,workspace,title,updated) VALUES(?,?,?,?)",[thread,this.workspace,title,Date.now()]);
    return thread;
  }

  settleSteer({parent,attempt,request}:RequestKey,run:string,receipt:Exclude<Receipt,"sending">) {
    const saved=this.db.run<[string,string,string,string,string]>(`UPDATE thread_requests SET receipt=? WHERE parent=? AND attempt=? AND request=? AND run_id=? AND receipt='sending'`,
      [receipt,parent,attempt,request,run]);
    if (!saved.changes) throw new Error("Request already settled");
  }

  reserve(parent:string,attempt:string,request:string,fields:unknown[],apply:()=>{thread:string;run?:string;steering?:boolean}) {
    const signature=Bun.SHA256.hash(JSON.stringify(fields),"hex");
    return this.db.transaction(()=>{
      this.requireCaller(parent,attempt);
      const prior=this.db.query<PriorRequest, [string,string,string]>("SELECT destination,signature,run_id,receipt FROM thread_requests WHERE parent=? AND attempt=? AND request=?").get(parent,attempt,request);
      if (prior) {
        if (prior.signature!==signature || !prior.destination) throw new Error("Request ID already used");
        if (prior.receipt!=="accepted") throw new Error(`${unresolved[prior.receipt]}. Do not resend.`);
        return {thread:prior.destination,run:prior.run_id ?? undefined,duplicate:true};
      }
      if (this.db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM delegated_tasks WHERE parent=? AND attempt=? AND request=?").get(parent,attempt,request)) {
        throw new Error("Request ID already used");
      }
      const {thread,run,steering}=apply();
      this.db.run<[string,string,string,string,string|null,string|null,string]>("INSERT INTO thread_requests(parent,attempt,request,signature,destination,run_id,receipt) VALUES(?,?,?,?,?,?,?)",
        [parent,attempt,request,signature,thread,run ?? null,steering ? "sending" : "accepted"]);
      return {thread,run,duplicate:false};
    })();
  }
}
