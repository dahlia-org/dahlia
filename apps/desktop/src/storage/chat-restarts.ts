import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { chatImageLimits, type ChatTarget } from "../contract/assistant";
import { validModelChoice } from "../contract/generation-models";
import type { ModelChoice } from "../contract/provider";
import type { ChatAttempt } from "./chat-attempts";
import { startWork } from "./chat-work";

export type RestartBinding = {
  target:ChatTarget; connection:string; model:ModelChoice;
  source:{kind:"manual";fingerprint:string;first:boolean;agentRevision?:number;memoryRevision?:number} | {kind:"request";job:string};
};
export type RestartCandidate = ChatAttempt & {position:number;through:number;binding:string};
type StoredBinding = RestartBinding & {digest:string};
type InputRow = {position:number;body:string;fresh:number;steer:number;origin:string|null;job:string|null;images:string|null};

function inputDigest(previous:string,body:string,images:Uint8Array[]=[]) {
  const hash=new Bun.CryptoHasher("sha256");
  hash.update(JSON.stringify([previous,body,images.map(image=>image.byteLength)]));
  for (const image of images) hash.update(image);
  return hash.digest("hex");
}

const text=(value:unknown):value is string=>typeof value==="string" && !!value;
const revision=(value:unknown):value is number|undefined=>value===undefined || Number.isSafeInteger(value);

// Rebuilds the binding from known fields so a damaged row cannot steer recovery to another target or job.
export function storedBinding(raw:string):StoredBinding {
  const {target,connection,model,source,digest}=Object(JSON.parse(raw));
  const {id,scope}=Object(target), {kind,job,fingerprint,first,agentRevision,memoryRevision}=Object(source);
  if (typeof id!=="string" || (scope==="personal")!==(id==="") || scope!==undefined && scope!=="personal" && scope!=="agent" || !text(connection) ||
      !validModelChoice(model) || !text(digest)) throw new Error("Chat restart unavailable");
  const {provider,model:name,thinking}=model;
  const binding={target:{id,...scope!==undefined && {scope}},connection,model:{provider,model:name,...thinking!==undefined && {thinking}},digest};
  if (kind==="request" && text(job)) return {...binding,source:{kind,job}};
  if (kind==="manual" && text(fingerprint) && typeof first==="boolean" && revision(agentRevision) && revision(memoryRevision)) {
    return {...binding,source:{kind,fingerprint,first,agentRevision,memoryRevision}};
  }
  throw new Error("Chat restart unavailable");
}

export class ChatRestarts {
  constructor(private db:Database) {}

  record({attempt}:ChatAttempt,position:number,binding:RestartBinding,body:string,images?:Uint8Array[]) {
    const job=binding.source.kind==="request" ? binding.source.job : null;
    const digest=inputDigest("",body,images);
    this.db.run<[string,number,number,string,string|null]>("INSERT INTO chat_restarts(attempt,position,through,binding,job) VALUES(?,?,?,?,?)",
      [attempt,position,position,JSON.stringify({...binding,digest}),job]);
  }

  disarm({attempt}:ChatAttempt) {
    this.db.run<[string]>("DELETE FROM chat_restarts WHERE attempt=?",[attempt]);
  }

  steering(question:ChatAttempt) {
    if (!this.db.run<[string]>("UPDATE chat_restarts SET steering=1 WHERE attempt=? AND steering=0",[question.attempt]).changes) {
      this.disarm(question);
    }
  }

  confirmed({attempt}:ChatAttempt,position:number,body:string,images?:Uint8Array[]) {
    const row=this.db.query<{digest:string}, [string]>(`SELECT CASE WHEN json_valid(binding) THEN json_extract(binding,'$.digest') END digest
      FROM chat_restarts WHERE attempt=? AND steering=1`).get(attempt);
    if (typeof row?.digest!=="string" || !row.digest) return;
    this.db.run<[number,string,string]>("UPDATE chat_restarts SET through=?,steering=0,binding=json_set(binding,'$.digest',?) WHERE attempt=?",
      [position,inputDigest(row.digest,body,images),attempt]);
  }

  prepare(connection?:string) {
    this.db.run<[string|null]>(`DELETE FROM chat_restarts WHERE steering OR ?1 IS NULL OR
      CASE WHEN json_valid(binding) THEN json_extract(binding,'$.connection') IS NOT ?1 ELSE 1 END
      OR NOT EXISTS(SELECT 1 FROM chat_attempts a WHERE a.attempt=chat_restarts.attempt AND a.status='interrupted')`,[connection ?? null]);
  }

  pending(job?:string) {
    return this.db.query<RestartCandidate, [string|null]>(`SELECT a.thread,a.attempt,r.position,r.through,r.binding
      FROM chat_restarts r JOIN chat_attempts a ON a.attempt=r.attempt
      WHERE a.status='interrupted' AND r.steering=0 AND r.job IS ? ORDER BY r.position`).all(job ?? null);
  }

  inputs({thread,position,through,binding}:RestartCandidate,job?:string) {
    const rows=this.db.query<InputRow, [InputId<"thread">,number,number]>(`SELECT rowid position,body,fresh_session fresh,steer,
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
      const parts=row.images ? this.db.query<{jpeg:Uint8Array}, [string]>("SELECT jpeg FROM chat_images WHERE image_group=? ORDER BY ordinal").all(row.images) : [];
      if (row.images && !parts.length) throw new Error("Chat images unavailable");
      for (const {jpeg} of parts) {
        bytes+=jpeg.byteLength;
        if (bytes>chatImageLimits.totalBytes || images.length>=chatImageLimits.count) throw new Error("Chat images too large");
        images.push(Buffer.from(jpeg).toString("base64"));
      }
      digest=inputDigest(digest,row.body,parts.map(part=>part.jpeg));
    }
    const {source,digest:expected}=storedBinding(binding);
    if ((source.kind==="request" ? source.job : undefined)!==job) throw new Error("Chat input unavailable");
    if (digest!==expected) throw new Error("Chat input changed");
    return {prompt:rows[0].body,freshSession:rows[0].fresh ? true as const : undefined,
      followUps:rows.slice(1).map(row=>row.body),images:images.length ? images : undefined};
  }

  resume(candidate:RestartCandidate,now=Date.now()):ChatAttempt {
    return this.db.transaction(()=>{
      const {thread,attempt:previous,through}=candidate;
      const attempt=crypto.randomUUID();
      const recent=this.db.query<{count:number}, [InputId<"thread">,number]>(`SELECT count(*) count FROM chat_restart_events
        WHERE thread=? AND created>?`).get(thread,now-300_000)!;
      if (recent.count>=3 || !this.db.run<[string,InputId<"thread">,string,number]>(`UPDATE chat_attempts SET attempt=?1,status='running'
        WHERE thread=?2 AND attempt=?3 AND status='interrupted' AND EXISTS(SELECT 1 FROM chat_restarts
          WHERE attempt=?3 AND through=?4 AND NOT steering) AND (SELECT max(rowid) FROM messages WHERE thread=?2)=?4`,
        [attempt,thread,previous,through]).changes) throw new Error("Chat cannot resume");
      this.db.run<[string,string,string,number,number]>("INSERT INTO chat_restart_events(thread,previous,attempt,position,created) VALUES(?,?,?,?,?)",
        [thread,previous,attempt,through,now]);
      startWork(this.db,{thread,attempt},candidate.position,now);
      return {thread,attempt};
    })();
  }
}
