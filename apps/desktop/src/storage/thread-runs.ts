import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatTarget } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import type { AssistantStore } from "./assistant";
import type { ChatAttempt } from "./chat-attempts";
import type { RestartCandidate } from "./chat-restarts";
import { sessionContext } from "./conversation-log";
import { chargeRun, requireRunBudget } from "./run-budget";
import type { RequestKey } from "./thread-directory";
import { ThreadRunQueries, type ThreadJob } from "./thread-run-queries";

export type ThreadAssignment={
  parent:string; attempt:string; request:string; prompt:string; model:ModelChoice; recipient:ModelChoice; connection:string;
  route:{title:string}|{destination:string;mode:"auto"|"queue"|"steer";through:number};
};

export class ThreadRuns extends ThreadRunQueries {
  constructor(db:Database,private assistant:AssistantStore) {
    super(db);
  }

  snapshot(destination:string,through:number) {
    const context=through ? sessionContext(this.db,destination,through+1) : undefined;
    return {context,digest:context ? Bun.SHA256.hash(JSON.stringify(context),"hex") : null};
  }

  confirmedContext({destination,through,contextDigest}:ThreadJob) {
    const {context,digest}=this.snapshot(destination,through);
    if (contextDigest!==digest) throw new Error("Thread history changed. Confirm again.");
    return context;
  }

  recover(connection?:string) {
    this.db.transaction(()=>{
      this.assistant.restarts.prepare(connection);
      this.db.run("UPDATE thread_requests SET receipt='unknown' WHERE receipt='sending'");
      this.db.run<[number|null,string|null]>(`UPDATE thread_runs SET status=CASE WHEN status IN ('queued','running') THEN 'interrupted' ELSE status END,
        finished=coalesce(finished,?1),delivery=CASE WHEN delivery IN ('pending','relaying') THEN 'held' ELSE delivery END
        WHERE (status IN ('queued','running') OR delivery IN ('pending','relaying')) AND (connection IS NOT ?2 OR delivery='relaying')`,
        [Date.now(),connection ?? null]);
      this.db.run<[number|null]>(`UPDATE thread_runs SET status='interrupted',finished=? WHERE status IN ('running','queued') AND started IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM chat_restarts WHERE job=thread_runs.id)`,[Date.now()]);
      this.db.run("UPDATE thread_runs SET status='queued' WHERE status='running'");
    })();
  }

  reserve(input:ThreadAssignment,steer?:string) {
    const {parent,attempt,request,prompt,model,recipient,connection,route}=input;
    const {directory}=this.assistant;
    const launch="title" in route;
    const signature=launch ? ["launch",route.title,prompt] : ["send",route.destination,route.mode,prompt];
    return directory.reserve(parent,attempt,request,signature,()=>{
      const thread=launch ? directory.empty(route.title) : route.destination;
      const item=directory.describe(parent,[],thread);
      if (item.source!=="personal" && item.source!=="meeting") throw new Error("Thread unavailable");
      if (steer) {
        if (launch || this.read(parent,thread,steer).status!=="running") throw new Error("Thread run changed");
        return {thread,run:steer,steering:true};
      }
      if (!launch && route.mode==="steer") throw new Error("Cannot steer this run");
      requireRunBudget(this.db,parent,attempt);
      const run=crypto.randomUUID();
      const through=launch ? 0 : route.through;
      this.db.run<[string,InputId<"thread">,string,string,string,number,number,string,string,string,string,string|null]>(`INSERT INTO thread_runs(id,parent,attempt,destination,prompt,created,through,connection,model,recipient,delivery,caller_through,context_digest)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,(SELECT max(rowid) FROM messages WHERE thread=?2),?)`,[run,parent,attempt,thread,prompt,Date.now(),through,
        connection,JSON.stringify(model),JSON.stringify(recipient),launch ? "none" : "pending",this.snapshot(thread,through).digest]);
      return {thread,run};
    });
  }

  private mark(thread:string,id:string,origin:"request"|"answer") {
    this.db.run<[string|null,string|null,InputId<"thread">]>(`UPDATE messages SET thread_run=?,thread_origin=? WHERE rowid=(SELECT max(rowid) FROM messages WHERE thread=?)`,
      [id,origin,thread]);
  }

  start(job:ThreadJob,target:ChatTarget,restart?:RestartCandidate) {
    const {id,destination:thread,prompt}=job;
    return this.db.transaction(()=>{
      if (this.sessionChanged(thread,job.through) || this.sessionChanged(job.parent,job.callerThrough)) throw new Error("Thread session changed");
      this.confirmedContext(job);
      if (!this.db.run<[number|null,string]>("UPDATE thread_runs SET status='running',started=coalesce(started,?) WHERE id=? AND status='queued'",[Date.now(),id]).changes) {
        throw new Error("Thread run changed");
      }
      if (job.started!==null) {
        if (!restart || restart.thread!==thread) throw new Error("Thread input unavailable");
        return this.assistant.restarts.resume(restart);
      }
      const question=this.assistant.acceptQuestion({...target,thread,prompt},{restart:{target,model:job.model,
        connection:job.connection,source:{kind:"request",job:id}}});
      this.mark(thread,id,"request");
      return question;
    })();
  }

  private sessionChanged(thread:string,through:number) {
    return !!this.db.query<{"1":number}, [InputId<"thread">,number]>("SELECT 1 FROM messages WHERE thread=? AND fresh_session=1 AND rowid>? LIMIT 1").get(thread,through);
  }

  steer(id:string,target:ChatTarget,question:ChatAttempt,prompt:string,key:RequestKey) {
    this.db.transaction(()=>{
      this.assistant.directory.settleSteer(key,id,"accepted");
      this.assistant.acceptInstruction({...target,thread:question.thread,prompt},question);
      this.mark(question.thread,id,"request");
    })();
  }

  finish(id:string,target:ChatTarget,question:ChatAttempt,body:string) {
    this.db.transaction(()=>{
      if (!this.db.run<[number|null,string,string]>("UPDATE thread_runs SET status='completed',finished=? WHERE id=? AND status='running' AND destination=?",
        [Date.now(),id,question.thread]).changes) throw new Error("Thread run changed");
      this.assistant.finishQuestion(target,question,body);
      this.mark(question.thread,id,"answer");
    })();
  }

  end(id:string,status:"failed"|"interrupted"|"cancelled",question?:ChatAttempt) {
    this.db.transaction(()=>{
      this.db.run<[string,number|null,string]>(`UPDATE thread_runs SET status=?1,finished=?2,delivery=CASE WHEN ?1='cancelled' AND delivery='pending'
        THEN 'held' ELSE delivery END WHERE id=?3 AND status IN ('queued','running')`,[status,Date.now(),id]);
      if (question) this.assistant.failQuestion(question,status==="cancelled",true);
    })();
  }

  suppress({thread,attempt}:ChatAttempt) {
    this.db.run<[string,string]>("UPDATE thread_runs SET delivery='held' WHERE parent=? AND attempt=? AND delivery='pending'",[thread,attempt]);
  }

  receive(parent:string,id:string) {
    return !!this.db.run<[string,string]>(`UPDATE thread_runs SET delivery='received' WHERE parent=? AND id=? AND delivery='pending'
      AND status NOT IN ('queued','running')`,[parent,id]).changes;
  }

  relay({parent,attempt,id,callerThrough}:ThreadJob) {
    return this.db.transaction(()=>{
      if (!this.db.run<[string]>(`UPDATE thread_runs SET delivery='relaying' WHERE id=? AND delivery='pending'
        AND status NOT IN ('queued','running')`,[id]).changes) return false;
      if (!this.sessionChanged(parent,callerThrough) && chargeRun(this.db,parent,attempt)) return true;
      this.report(id);
      return false;
    })();
  }

  report(id:string,summary?:string) {
    if (!summary) {
      this.db.run<[string]>("UPDATE thread_runs SET delivery='held' WHERE id=? AND delivery IN ('pending','relaying')",[id]);
      return;
    }
    this.db.transaction(()=>{
      const row=this.db.query<{parent:string}, [string]>(`UPDATE thread_runs SET delivery='notified'
        WHERE id=? AND delivery='relaying' RETURNING parent`).get(id);
      if (!row) return;
      const now=Date.now();
      this.db.run<[number,string]>("UPDATE threads SET updated=?,restored=0 WHERE id=?",[now,row.parent]);
      this.db.run<[InputId<"thread">]>("UPDATE messages SET unread_reply=NULL WHERE thread=? AND unread_reply IS NOT NULL",[row.parent]);
      this.db.run<[string,string,number,string|null,string|null]>(`INSERT INTO messages(thread,role,body,created,thread_origin,thread_run,unread_reply)
        VALUES(?,'assistant',substr(?,1,2000),?,'notice',?,?)`,[row.parent,summary,now,id,id]);
    })();
  }
}
