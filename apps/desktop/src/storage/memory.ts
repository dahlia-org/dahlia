import type { Database } from "bun:sqlite";
import { allowsMemoryReview, type MemoryPreferences } from "../contract/ai-preferences";
import type { MemoryStatus } from "../contract/assistant";

const current=`SELECT id FROM threads WHERE agent=a.id AND archived=0 AND private_dialogue=1 ORDER BY updated DESC,rowid DESC LIMIT 1`;
const localDay=new Intl.DateTimeFormat("sv-SE",{year:"numeric",month:"2-digit",day:"2-digit"});

export function memoryStatus(db:Database,workspace:string,{agentMemory,memoryReview}:MemoryPreferences):MemoryStatus {
  const rows=db.query<{id:string;name:string;dreaming:number;paused:number},[string]>(`
    SELECT id,name,dreaming,paused FROM agents WHERE workspace=? AND remember=1 ORDER BY name COLLATE NOCASE,id`).all(workspace);
  return {agentMemory,memoryReview,agents:rows.map(({id,name,dreaming,paused})=>({id,name,dreaming:!!dreaming,paused:!!paused}))};
}

export function memoryRevisions(db:Database,workspace:string) {
  const row=db.query<{sharing:number;review:number},[string]>("SELECT sharing,review FROM memory_access WHERE workspace=?").get(workspace);
  return {sharing:row?.sharing || undefined,review:row?.review ?? 0};
}

export function updateMemoryAccess(db:Database,workspace:string,previous:MemoryPreferences,next:MemoryPreferences) {
  const sharingChanged=previous.agentMemory!==next.agentMemory;
  const reviewChanged=allowsMemoryReview(previous)!==allowsMemoryReview(next);
  if (!sharingChanged && !reviewChanged) return;
  db.run(`INSERT INTO memory_access(workspace,sharing,review) VALUES(?,?,?) ON CONFLICT(workspace) DO UPDATE SET
    sharing=sharing+excluded.sharing,review=review+excluded.review`,[workspace,Number(sharingChanged),Number(reviewChanged)]);
  if (!allowsMemoryReview(next)) db.run(`UPDATE messages SET pending_memory=0 WHERE pending_memory=1 AND thread IN
    (SELECT id FROM threads WHERE workspace=? AND agent IS NOT NULL)`,[workspace]);
}

export function memoryWindow(db:Database,workspace:string,cutoff:number) {
  const previous=new Date(cutoff);
  previous.setDate(previous.getDate()-1);
  const next=db.query<{id:string;thread:string;start:number},[number,string,number,number]>(`SELECT a.id,m.thread,coalesce(c.cutoff,?) AS start
    FROM messages m JOIN threads t ON t.id=m.thread JOIN agents a ON a.id=t.agent
    LEFT JOIN memory_checkpoints c ON c.agent=a.id WHERE a.workspace=? AND a.remember=1 AND a.dreaming=1 AND a.paused=0
    AND a.reviewed<? AND m.pending_memory=1 AND m.created>=start AND m.created<? AND t.id=(${current}) ORDER BY m.created LIMIT 1`)
    .get(previous.getTime(),workspace,cutoff,cutoff);
  if (!next) return;
  const turns=db.query<{question:string;answer:string;asked:number;created:number},[string,number,number]>(`SELECT
    substr(q.body,1,8000) AS question,substr(m.body,1,8000) AS answer,q.created AS asked,m.created FROM messages m
    JOIN messages q ON q.rowid=(SELECT max(rowid) FROM messages WHERE thread=m.thread AND rowid<m.rowid) AND q.role='user'
    WHERE m.thread=? AND m.pending_memory=1 AND m.created>=? AND m.created<? ORDER BY m.created DESC,m.rowid DESC LIMIT 100`)
    .all(next.thread,next.start,cutoff);
  const dialogue:{role:string;date:string;text:string}[]=[];
  let remaining=32000;
  for (const {question,answer,asked,created} of turns) {
    for (const [role,time,text] of [["user",asked,question],["assistant",created,answer]] as const) {
      const size=Buffer.byteLength(text);
      if (size>remaining) break;
      remaining-=size;
      dialogue.splice(role==="user" ? 0 : 1,0,{role,date:localDay.format(time),text});
    }
  }
  if (!dialogue.length) return;
  return {id:next.id,dialogue,valid:()=>!!db.query(`SELECT 1 FROM agents a WHERE a.id=? AND (${current})=?`).get(next.id,next.thread)};
}
