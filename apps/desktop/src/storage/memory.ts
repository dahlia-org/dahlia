import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { sameChoice } from "../contract/agent-model";
import { agentModel } from "./agent-model";

const current=`SELECT id FROM threads WHERE agent=a.id AND archived=0 AND private_dialogue=1 ORDER BY updated DESC,rowid DESC LIMIT 1`;
const localDay=new Intl.DateTimeFormat("sv-SE",{year:"numeric",month:"2-digit",day:"2-digit"});

export function memoryWindow(db:Database,workspace:string,now:number) {
  const midnight=new Date(now).setHours(0,0,0,0);
  const candidates=db.query<{id:string; thread:InputId<"thread">; dreamTime:string; start:number|null}, [string,number,number]>(`
    SELECT a.id,m.thread,a.dreamTime,c.cutoff AS start
    FROM messages m JOIN threads t ON t.id=m.thread JOIN agents a ON a.id=t.agent
    JOIN agent_models model ON model.agent=a.id AND model.kind='unattended'
    LEFT JOIN memory_checkpoints c ON c.agent=a.id WHERE a.workspace=? AND a.dreaming=1 AND a.paused=0
    AND a.reviewed<? AND m.pending_memory=1 AND m.created<? AND t.id=(${current})
    GROUP BY a.id ORDER BY min(m.created),a.id`).all(workspace,midnight,now);
  for (const {id,thread,dreamTime,start} of candidates) {
    const [hour,minute]=dreamTime.split(":").map(Number);
    const cutoff=new Date(now).setHours(hour!,minute!,0,0);
    if (!Number.isFinite(cutoff) || cutoff>now) continue;
    const previous=new Date(now);
    previous.setDate(previous.getDate()-1);
    const dialogue=memoryDialogue(db,thread,start ?? previous.setHours(hour!,minute!,0,0),cutoff);
    if (!dialogue.length) continue;
    const model=agentModel(db,workspace,id,"unattended");
    if (!model) continue;
    return {id,cutoff,model,dialogue,valid:()=>sameChoice(model,agentModel(db,workspace,id,"unattended")) &&
      !!db.query<{"1":number}, [string,string]>(`SELECT 1 FROM agents a WHERE a.id=? AND (${current})=?`).get(id,thread)};
  }
}

function memoryDialogue(db:Database,thread:string,start:number,cutoff:number) {
  const turns=db.query<{question:string; answer:string; asked:number; created:number}, [InputId<"thread">,number,number]>(`SELECT
    substr(q.body,1,8000) AS question,substr(m.body,1,8000) AS answer,q.created AS asked,m.created FROM messages m
    JOIN messages q ON q.rowid=(SELECT max(rowid) FROM messages WHERE thread=m.thread AND rowid<m.rowid) AND q.role='user'
    WHERE m.thread=? AND m.pending_memory=1 AND m.created>=? AND m.created<? ORDER BY m.created DESC,m.rowid DESC LIMIT 100`)
    .all(thread,start,cutoff);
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
  return dialogue;
}
