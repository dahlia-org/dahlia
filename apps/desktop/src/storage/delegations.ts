import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatTarget } from "../contract/assistant";
import { delegationExcerpt, type Delegation, type DelegationCard } from "../contract/delegations";
import type { ModelChoice, Thinking } from "../contract/provider";
import { chargeRun, requireRunBudget } from "./run-budget";

export type Assignment={
  parent:string; attempt:string; request:string; title:string; prompt:string;
  model:ModelChoice; recipient:ModelChoice; connection:string; agentRevision?:number;
};
export type DelegationJob={
  id:string; parent:string; attempt:string; agent:string|null; agentRevision:number|null; meeting:string|null;
  connection:string; provider:string; model:string; thinking:Thinking|null; status:Delegation["status"];
  recipientProvider:string; recipientModel:string; recipientThinking:Thinking|null;
};
const owner=`FROM delegated_tasks d JOIN threads c ON d.parent=c.id AND d.agent IS c.agent WHERE c.workspace=?1`;
const canRelay=`NOT EXISTS(SELECT 1 FROM chat_attempts WHERE thread=d.parent AND status='running')
  AND NOT EXISTS(SELECT 1 FROM delegated_tasks r WHERE r.parent=d.parent AND r.delivery='relaying')`;
const preview=`substr(d.body,1,${delegationExcerpt}) AS excerpt,coalesce(length(d.body),0) AS characters`;
const cardFields=`d.id,d.title,d.created,d.started,d.finished,d.status,d.delivery`;
const cardPreview=`${cardFields},substr(d.prompt,1,240) prompt,substr(d.summary,1,240) summary`;
const fields=`${cardFields},d.model,d.provider,substr(d.summary,1,${delegationExcerpt}) AS summary,${preview}`;
type Preview={excerpt:string|null;characters:number};
type Row=Omit<Delegation,"truncated"|"answerPages"> & Preview;
const present=({characters,...item}:Row):Delegation=>({...item,truncated:characters>delegationExcerpt,answerPages:Math.ceil(characters/delegationExcerpt)});
export type DelegationInput={prompt:string;excerpt:string|null;truncated:boolean};

export function helpersByMessage(db:Database,thread:string,positions:number[]) {
  const groups=new Map<number,DelegationCard[]>();
  if (!positions.length) return groups;
  const rows=db.query<DelegationCard & {anchor:number}, [string,string]>(`SELECT ${cardPreview},d.anchor FROM delegated_tasks d
    WHERE d.parent=? AND d.anchor IN (SELECT value FROM json_each(?)) ORDER BY d.rowid DESC`).iterate(thread,JSON.stringify(positions));
  for (const {anchor,...item} of rows) {
    const group=groups.get(anchor) ?? [];
    group.push(item);
    groups.set(anchor,group);
  }
  return groups;
}

export function delegationTarget(job:DelegationJob):ChatTarget {
  if (job.agent) return {scope:"agent",id:job.agent};
  return job.meeting ? {id:job.meeting} : {id:"",scope:"personal"};
}

export class DelegationStore {
  constructor(private db:Database,private workspace:string) {
    db.run<[string]>(`UPDATE delegated_tasks SET status=CASE WHEN status IN ('queued','running') THEN 'interrupted' ELSE status END,
      delivery='held' WHERE delivery IN ('pending','relaying') AND parent IN (SELECT id FROM threads WHERE workspace=?)`,[workspace]);
  }

  launch(input:Assignment) {
    const {parent,attempt,request,title,prompt,model,recipient,connection,agentRevision}=input;
    const signature=Bun.SHA256.hash(JSON.stringify([title,prompt,model.provider,model.model,model.thinking]),"hex");
    return this.db.transaction(()=>{
      const source=this.db.query<{agent:string|null}, [string,string,string]>(`SELECT c.agent FROM threads c
        JOIN chat_attempts a ON a.thread=c.id AND a.attempt=?3 AND a.status='running'
        WHERE c.workspace=?1 AND c.id=?2 AND c.archived=0 AND NOT EXISTS(SELECT 1 FROM tasks WHERE thread=c.id)`)
        .get(this.workspace,parent,attempt);
      if (!source) throw new Error("Parent turn unavailable");
      const prior=this.db.query<{id:string; signature:string}, [string,string,string]>(`SELECT id,signature FROM delegated_tasks
        WHERE parent=? AND attempt=? AND request=?`).get(parent,attempt,request);
      if (prior) {
        if (prior.signature!==signature) throw new Error("Request ID already used");
        return {id:prior.id,duplicate:true};
      }
      if (this.db.query<{"1":number}, [string,string]>("SELECT 1 FROM worker_dispatches WHERE origin=? AND request=?").get(parent,`${attempt}:${request}`) ||
          this.db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM thread_requests WHERE parent=? AND attempt=? AND request=?").get(parent,attempt,request)) {
        throw new Error("Request ID already used");
      }
      requireRunBudget(this.db,parent,attempt);
      const id=crypto.randomUUID();
      this.db.run<[string,InputId<"thread">,string,string,string,string|null,number|null,string,string,number,string,string,string|null,string,string,string,string|null]>(`INSERT INTO delegated_tasks(id,parent,attempt,request,signature,agent,agentRevision,title,prompt,created,
        provider,model,thinking,connection,recipientProvider,recipientModel,recipientThinking,anchor)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,(SELECT max(rowid) FROM messages WHERE thread=?2))`,
        [id,parent,attempt,request,signature,source.agent,agentRevision ?? null,title,prompt,Date.now(),model.provider,model.model,
          model.thinking ?? null,connection,recipient.provider,recipient.model,recipient.thinking ?? null]);
      this.db.run<[InputId<"thread">,string]>("UPDATE chat_attempts SET retryable=0 WHERE thread=? AND attempt=?",[parent,attempt]);
      return {id,duplicate:false};
    })();
  }

  list(parent:string,before?:string) {
    const rows=this.db.query<DelegationCard, [string,string,string|null]>(`SELECT ${cardPreview} ${owner} AND d.parent=?2
      AND (?3 IS NULL OR (d.created,d.rowid)<(SELECT created,rowid FROM delegated_tasks WHERE id=?3 AND parent=?2))
      ORDER BY d.created DESC,d.rowid DESC LIMIT 7`).all(this.workspace,parent,before ?? null);
    return {items:rows.slice(0,6),next:rows.length>6 ? rows[5]!.id : undefined};
  }

  read(parent:string,id:string) {
    return this.lookup(parent,id,false);
  }

  details(parent:string,id:string) {
    return this.lookup(parent,id,true);
  }

  private lookup(parent:string,id:string,fullPrompt:boolean) {
    const prompt=fullPrompt ? "d.prompt" : "substr(d.prompt,1,240) prompt";
    const row=this.db.query<Row, [string,string,string]>(`SELECT ${fields},${prompt} ${owner} AND d.parent=?2 AND d.id=?3`)
      .get(this.workspace,parent,id);
    if (!row) throw new Error(fullPrompt ? "ヘルパーの回答を読み込めませんでした。" : "Delegation unavailable");
    return present(row);
  }

  result(parent:string,id:string,page:number) {
    if (!Number.isSafeInteger(page) || page<0 || page*delegationExcerpt>=2147483647) throw new Error("Invalid result page");
    const row=this.db.query<{text:string}, [string,string,string,number]>(`SELECT substr(d.body,?4,${delegationExcerpt}) AS text
      ${owner} AND d.parent=?2 AND d.id=?3 AND d.status='completed'`).get(this.workspace,parent,id,page*delegationExcerpt+1);
    if (!row?.text) throw new Error("ヘルパーの回答を読み込めませんでした。");
    return row.text;
  }

  receive(parent:string,id:string) {
    return this.db.transaction(()=>{
      const item=this.read(parent,id);
      if (item.status==="completed" && (item.delivery==="pending" || item.delivery==="held")) {
        this.db.run<[string]>("UPDATE delegated_tasks SET delivery='received' WHERE id=?",[id]);
        item.delivery="received";
      }
      return item;
    })();
  }

  cancel(parent:string,id:string) {
    this.read(parent,id);
    return !!this.db.run<[number|null,string,string]>(`UPDATE delegated_tasks SET status='cancelled',delivery='received',finished=?
      WHERE parent=? AND id=? AND status IN ('queued','running')`,[Date.now(),parent,id]).changes;
  }

  stopNotification(parent:string,id:string) {
    this.read(parent,id);
    return !!this.db.run<[string,string]>(`UPDATE delegated_tasks SET delivery='held'
      WHERE parent=? AND id=? AND status='completed' AND delivery IN ('pending','relaying')`,[parent,id]).changes;
  }

  get pending() {
    return !!this.db.query<{"1":number}, [string]>(`SELECT 1 ${owner} AND d.delivery='pending' LIMIT 1`).get(this.workspace);
  }

  parentThreads(target:ChatTarget) {
    const agent=target.scope==="agent" ? target.id : null;
    const meeting=target.scope ? null : target.id;
    return this.db.query<{parent:string}, [string,string|null,InputId<"meeting">|null]>(`SELECT DISTINCT d.parent ${owner}
      AND c.agent IS ?2 AND c.meeting IS ?3 AND d.delivery IN ('pending','relaying')`).all(this.workspace,agent,meeting);
  }

  next(notifications:boolean,occupied:string[]) {
    return this.db.query<DelegationJob, [string,number,string]>(`SELECT d.id,d.parent,d.attempt,d.agent,d.agentRevision,c.meeting,
      d.connection,d.provider,d.model,d.thinking,d.recipientProvider,d.recipientModel,d.recipientThinking,d.status ${owner}
      AND d.delivery='pending' AND (d.status='queued' OR (?2 AND d.status='completed'
        AND d.parent NOT IN (SELECT value FROM json_each(?3)) AND ${canRelay}))
      ORDER BY d.created,d.rowid LIMIT 1`).get(this.workspace,Number(notifications),JSON.stringify(occupied));
  }

  begin(job:DelegationJob):DelegationInput|undefined {
    return this.db.transaction(()=>{
      const {id,parent,attempt,status}=job;
      const relay=status==="completed";
      if ((!relay && status!=="queued") || !this.db.query<{"1":number}, [string,string,string,string]>(`SELECT 1 ${owner} AND d.id=?2 AND d.parent=?3 AND d.attempt=?4
        ${relay ? `AND ${canRelay}` : ""}`).get(this.workspace,id,parent,attempt)) return;
      const started=relay ? this.db.run<[string,string]>(`UPDATE delegated_tasks SET delivery='relaying'
        WHERE id=? AND parent=? AND status='completed' AND delivery='pending'`,[id,parent]) :
        this.db.run<[number|null,string,string]>(`UPDATE delegated_tasks SET status='running',started=?
          WHERE id=? AND parent=? AND status='queued' AND delivery='pending'`,[Date.now(),id,parent]);
      if (!started.changes) return;
      if (relay && !chargeRun(this.db,parent,attempt)) {
        this.hold(job);
        return;
      }
      const {prompt,excerpt,characters}=this.db.query<Preview & {prompt:string}, [string]>(`SELECT d.prompt,${preview}
        FROM delegated_tasks d WHERE d.id=?`).get(id)!;
      return {prompt,excerpt,truncated:characters>delegationExcerpt};
    })();
  }

  finish(job:DelegationJob,body:string) {
    if (job.status==="completed") {
      this.db.run<[string|null,number|null,string]>("UPDATE delegated_tasks SET delivery='notified',summary=substr(?,1,?) WHERE id=? AND delivery='relaying'",[body,delegationExcerpt,job.id]);
    } else {
      this.db.run<[string|null,number|null,string]>("UPDATE delegated_tasks SET status='completed',body=?,finished=? WHERE id=? AND status='running'",[body,Date.now(),job.id]);
    }
  }

  hold(job:DelegationJob,failed=false) {
    this.db.run<[number|null,string,string]>(`UPDATE delegated_tasks SET delivery='held',finished=CASE WHEN status='completed' THEN finished ELSE ? END,
      status=CASE WHEN status='completed' THEN status ELSE ? END WHERE id=? AND delivery IN ('pending','relaying')`,
      [Date.now(),failed ? "failed" : "interrupted",job.id]);
  }
}
