import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ThreadMessage } from "../contract/thread-review";

export type ReadWindow={limit:number; characters:number; before?:number; item?:number; offset:number};
type Row=Pick<ThreadMessage,"position"|"created"|"role"|"body"> & {
  agent_turn:"greeting"|"notice"|null; fresh_session:number; steer:number;
  thread_origin:ThreadMessage["threadOrigin"]|null; thread_run:string|null;
};

export function threadMessages(db:Database,thread:string,window:ReadWindow) {
  const {before,item,offset,limit,characters}=window;
  const rows=db.query<Row, [InputId<"thread">,number,number,number,number]>(`SELECT rowid AS position,created,role,
    substr(body,CASE WHEN rowid=?2 THEN ?3+1 ELSE 1 END,?4+1) AS body,agent_turn,fresh_session,steer,thread_origin,thread_run
    FROM messages WHERE thread=?1 AND rowid<=?2 ORDER BY rowid DESC LIMIT ?5`)
    .iterate(thread,item ?? (before===undefined ? Number.MAX_SAFE_INTEGER : before-1),offset,characters,limit+1);
  const messages:ThreadMessage[]=[];
  let remaining=characters;
  let more=false;
  for (const row of rows) {
    if (messages.length===limit || !remaining) { more=true; break; }
    const {position,role,created}=row;
    const units=Array.from(row.body);
    const truncated=units.length>remaining;
    messages.push({position,role,created,body:truncated ? units.slice(0,remaining).join("") : row.body,
      ...(row.agent_turn && {agentTurn:row.agent_turn}),...(row.fresh_session && {freshSession:true}),
      ...(row.thread_origin && {threadOrigin:row.thread_origin}),...(row.thread_run && {run:row.thread_run}),
      ...(row.steer && {steer:true}),...(position===item && {offset}),...(truncated && {truncated:true})});
    if (truncated) { more=true; break; }
    remaining-=units.length;
  }
  if (item!==undefined && (messages[0]?.position!==item || !messages[0].body)) throw new Error("Invalid continuation");
  return {messages,more};
}
