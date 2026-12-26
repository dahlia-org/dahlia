import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatFailure, ChatRetry } from "../contract/assistant";

export type ChatAttempt = {thread:string; attempt:string};
type FailedAttempt = {attempt:string; status:ChatFailure["status"]; retryable:number};

export class ChatAttempts {
  constructor(private db:Database) {
    db.run(`UPDATE chat_attempts SET status='interrupted',
      retryable=retryable AND NOT EXISTS(SELECT 1 FROM threads WHERE id=chat_attempts.thread AND agent IS NOT NULL)
      WHERE status='running'`);
  }

  failure(thread:string,position?:number) {
    const row=this.db.query<FailedAttempt, [InputId<"thread">]>(`SELECT attempt,status,retryable FROM chat_attempts
      WHERE thread=? AND status!='running'`).get(thread);
    if (!row) return;
    const {attempt,status,retryable}=row;
    return {attempt,status,retry:retryable && position!==undefined ? {attempt,position} : undefined};
  }

  requireRetry(thread:string,position:number,retry:ChatRetry) {
    if (!retry.attempt || position!==retry.position || this.failure(thread,position)?.retry?.attempt!==retry.attempt) {
      throw new Error("会話が更新されました。最新の質問を確認してください。");
    }
  }

  start(thread:string,retryable:boolean):ChatAttempt {
    const attempt=crypto.randomUUID();
    this.db.run<[string,string,number]>(`INSERT OR REPLACE INTO chat_attempts(thread,attempt,status,retryable) VALUES(?,?,'running',?)`,
      [thread,attempt,Number(retryable)]);
    return {thread,attempt};
  }

  requireRunning({thread,attempt}:ChatAttempt) {
    if (!this.db.query<{"1":number}, [InputId<"thread">,string]>("SELECT 1 FROM chat_attempts WHERE thread=? AND attempt=? AND status='running'").get(thread,attempt)) {
      throw new Error("会話が更新されました。最新の質問を確認してください。");
    }
  }

  complete({thread,attempt}:ChatAttempt) {
    if (!this.db.run<[InputId<"thread">,string]>("DELETE FROM chat_attempts WHERE thread=? AND attempt=? AND status='running'",[thread,attempt]).changes) {
      throw new Error("会話が更新されました。最新の質問を確認してください。");
    }
  }

  fail({thread,attempt}:ChatAttempt,cancelled:boolean,usedActions:boolean) {
    this.db.run<[string,number,InputId<"thread">,string]>(`UPDATE chat_attempts SET status=?,retryable=retryable AND ? WHERE thread=? AND attempt=? AND status='running'`,
      [cancelled ? "cancelled" : "failed",Number(!usedActions),thread,attempt]);
  }

  supersede(thread:string) {
    const previous=this.db.query<{attempt:string; status:string}, [InputId<"thread">]>("DELETE FROM chat_attempts WHERE thread=? RETURNING attempt,status").get(thread);
    if (previous?.status==="running") return {thread,attempt:previous.attempt};
  }
}
