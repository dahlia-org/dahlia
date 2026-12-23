import type { Database } from "bun:sqlite";
import { chatImageLimits, type ChatTarget } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import type { ChatAttempt } from "./chat-attempts";
import { startWork } from "./chat-work";

export type RestartBinding = {
  target:ChatTarget; connection:string; model:ModelChoice;
  source:{kind:"manual";fingerprint:string;first:boolean;agentRevision?:number;memoryRevision?:number} | {kind:"request";job:string};
};
export type RestartCandidate = ChatAttempt & {position:number;through:number;binding:string};
type InputRow = {position:number;body:string;fresh:number;steer:number;origin:string|null;job:string|null;images:string|null};

function inputDigest(previous:string,body:string,images:Uint8Array[]=[]) {
  const hash=new Bun.CryptoHasher("sha256");
  hash.update(JSON.stringify([previous,body,images.map(image=>image.byteLength)]));
  for (const image of images) hash.update(image);
  return hash.digest("hex");
}

export function migrateChatRestarts(db:Database) {
  db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS chat_restarts(
    attempt TEXT PRIMARY KEY NOT NULL REFERENCES chat_attempts(attempt) ON UPDATE CASCADE ON DELETE CASCADE,
    position INTEGER NOT NULL, through INTEGER NOT NULL, binding TEXT NOT NULL, steering INTEGER NOT NULL DEFAULT 0,
    job TEXT UNIQUE REFERENCES thread_runs(id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS chat_restart_events(
    thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE, previous TEXT PRIMARY KEY NOT NULL,
    attempt TEXT UNIQUE NOT NULL, position INTEGER NOT NULL, created INTEGER NOT NULL
  );
  CREATE INDEX IF NOT EXISTS chat_restart_history ON chat_restart_events(thread,position,created);
  PRAGMA user_version=67`))();
}

export class ChatRestarts {
  constructor(private db:Database) {}

  record({attempt}:ChatAttempt,position:number,binding:RestartBinding,body:string,images?:Uint8Array[]) {
    const job=binding.source.kind==="request" ? binding.source.job : null;
    const digest=inputDigest("",body,images);
    this.db.run("INSERT INTO chat_restarts(attempt,position,through,binding,job) VALUES(?,?,?,?,?)",
      [attempt,position,position,JSON.stringify({...binding,digest}),job]);
  }

  disarm({attempt}:ChatAttempt) {
    this.db.run("DELETE FROM chat_restarts WHERE attempt=?",[attempt]);
  }

  steering(question:ChatAttempt) {
    if (!this.db.run("UPDATE chat_restarts SET steering=1 WHERE attempt=? AND steering=0",[question.attempt]).changes) {
      this.disarm(question);
    }
  }

  confirmed({attempt}:ChatAttempt,position:number,body:string,images?:Uint8Array[]) {
    const row=this.db.query<{digest:string},[string]>(`SELECT json_extract(binding,'$.digest') digest
      FROM chat_restarts WHERE attempt=? AND steering=1`).get(attempt);
    if (!row?.digest) return;
    this.db.run("UPDATE chat_restarts SET through=?,steering=0,binding=json_set(binding,'$.digest',?) WHERE attempt=?",
      [position,inputDigest(row.digest,body,images),attempt]);
  }

  prepare(connection?:string) {
    this.db.run(`DELETE FROM chat_restarts WHERE steering OR ?1 IS NULL OR
      CASE WHEN json_valid(binding) THEN json_extract(binding,'$.connection') IS NOT ?1 ELSE 1 END
      OR NOT EXISTS(SELECT 1 FROM chat_attempts a WHERE a.attempt=chat_restarts.attempt AND a.status='interrupted')`,[connection ?? null]);
  }

  pending(job?:string) {
    return this.db.query<RestartCandidate,[string|null]>(`SELECT a.thread,a.attempt,r.position,r.through,r.binding
      FROM chat_restarts r JOIN chat_attempts a ON a.attempt=r.attempt
      WHERE a.status='interrupted' AND r.steering=0 AND r.job IS ? ORDER BY r.position`).all(job ?? null);
  }

  inputs({thread,position,through,binding}:RestartCandidate,job?:string) {
    const rows=this.db.query<InputRow,[string,number,number]>(`SELECT rowid position,body,fresh_session fresh,steer,
      thread_origin origin,thread_run job,image_group images FROM messages WHERE thread=? AND role='user'
      AND rowid BETWEEN ? AND ? ORDER BY rowid`).all(thread,position,through);
    if (rows[0]?.position!==position || rows.at(-1)?.position!==through || rows.some((row,index)=>
      row.origin!==(job ? "request" : null) || row.job!==(job ?? null) || !!row.steer!==(index>0) || !row.body.trim())) {
      throw new Error("Chat input unavailable");
    }
    const images:string[]=[];
    let bytes=0;
    let digest="";
    for (const row of rows) {
      const parts=row.images ? this.db.query<{jpeg:Uint8Array},[string]>("SELECT jpeg FROM chat_images WHERE image_group=? ORDER BY ordinal").all(row.images) : [];
      if (row.images && !parts.length) throw new Error("Chat images unavailable");
      for (const {jpeg} of parts) {
        bytes+=jpeg.byteLength;
        if (bytes>chatImageLimits.totalBytes || images.length>=chatImageLimits.count) throw new Error("Chat images too large");
        images.push(Buffer.from(jpeg).toString("base64"));
      }
      digest=inputDigest(digest,row.body,parts.map(part=>part.jpeg));
    }
    if (digest!==JSON.parse(binding).digest) throw new Error("Chat input changed");
    return {prompt:rows[0].body,freshSession:rows[0].fresh ? true as const : undefined,
      followUps:rows.slice(1).map(row=>row.body),images:images.length ? images : undefined};
  }

  resume(candidate:RestartCandidate,now=Date.now()):ChatAttempt {
    return this.db.transaction(()=>{
      const {thread,attempt:previous,through}=candidate;
      const attempt=crypto.randomUUID();
      const recent=this.db.query<{count:number},[string,number]>(`SELECT count(*) count FROM chat_restart_events
        WHERE thread=? AND created>?`).get(thread,now-300_000)!;
      if (recent.count>=3 || !this.db.run(`UPDATE chat_attempts SET attempt=?1,status='running'
        WHERE thread=?2 AND attempt=?3 AND status='interrupted' AND EXISTS(SELECT 1 FROM chat_restarts
          WHERE attempt=?3 AND through=?4 AND NOT steering) AND (SELECT max(rowid) FROM messages WHERE thread=?2)=?4`,
        [attempt,thread,previous,through]).changes) throw new Error("Chat cannot resume");
      this.db.run("INSERT INTO chat_restart_events(thread,previous,attempt,position,created) VALUES(?,?,?,?,?)",
        [thread,previous,attempt,through,now]);
      startWork(this.db,{thread,attempt},candidate.position,now);
      return {thread,attempt};
    })();
  }
}
