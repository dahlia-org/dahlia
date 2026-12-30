import type { AgentEventKind } from "../contract/agent-events";
import { recordAgentEvent } from "./agent-events";
import type { Database } from "bun:sqlite";
import { recordingData, type InboxSignal, type RecordingSignal, type TaskSignal } from "../contract/inbox-items";
import { openRecordingSignals, recordingSignal, reportTarget, signalDeadline } from "./recording-signals";
import type { Task } from "../contract/tasks";
import type { Reminders } from "./reminders";
import { linkSignals, relatedTasks } from "./signal-tasks";

// Scheduled events already have a user-authored action. Claim them directly instead of asking
// the notice model to interpret the same event and create a second task.
export function enqueueAutomation(db:Database,kind:AgentEventKind,{agent,prompt}:{agent:string;prompt:string},now:number,homeContext:boolean,meeting?:string) {
  const id=crypto.randomUUID();
  recordAgentEvent(db,id,agent,kind,now);
  db.run<[string,string|null,number,string]>(`INSERT INTO tasks(id,agent,prompt,meeting,created,homeContext)
    SELECT id,agent,?,?,received,? FROM agent_events WHERE id=?`,[prompt,meeting ?? null,Number(homeContext),id]);
  return id;
}

type SignalRow = {
  id:string; kind:InboxSignal["kind"]; at:number; note:string; item:string|null; answer:string|null;
  task:string|null; thread:string|null; topic:string|null; reference:string|null; itemKind:string|null;
  deadline:number|null;
};

const pendingReplies=`owner.workspace=?1 AND reply.responseEvent IS NOT NULL AND reply.handled IS NULL`;
const replies=`FROM agent_items reply JOIN agents owner ON owner.id=reply.agent`;
// Intake receipts and scheduled results routed to the inbox share one undecided-suggestion shape.
const receipts=`(SELECT receipt.task,source.agent,receipt.occurred,receipt.topic,
      json_object('service',json_extract(source.connection,'$.service'),'key',receipt.itemKey,'ref',receipt.reference) AS reference
    FROM intake_items receipt
    JOIN intake_sources source ON source.id=receipt.source
    WHERE NOT EXISTS(SELECT 1 FROM intake_decisions decision WHERE decision.task=receipt.task)
  UNION ALL SELECT result.task,scheduled.agent,result.occurred,NULL,NULL FROM schedule_results result
    JOIN tasks scheduled ON scheduled.id=result.task WHERE result.handled IS NULL)`;
const incoming=`FROM ${receipts} receipt JOIN tasks task ON task.id=receipt.task AND task.agent=receipt.agent JOIN agents owner ON owner.id=task.agent
  JOIN threads chat ON chat.id=task.thread AND chat.agent=task.agent AND chat.workspace=owner.workspace AND chat.archived=0
  WHERE owner.workspace=?1 AND task.runMode='automatic' AND task.status='completed' AND task.notice='suggestion' AND task.resolution IS NULL`;

const signals=`SELECT reminder.id,'reminder' AS kind,reminder.due AS at,reminder.note,
    NULL AS item,NULL AS answer,NULL AS task,NULL AS thread,NULL AS topic,NULL AS reference,NULL AS itemKind,NULL AS deadline
  FROM agent_reminders reminder JOIN agents owner ON owner.id=reminder.agent
  WHERE owner.workspace=?1 AND reminder.agent=?2
  UNION ALL
  SELECT reply.responseEvent,'reply',reply.updated,reply.title,reply.id,reply.answer,reply.task,chat.id,NULL,NULL,reply.kind,NULL
  ${replies}
  LEFT JOIN tasks related ON related.id=reply.task AND related.agent=reply.agent
  LEFT JOIN threads chat ON chat.id=related.thread AND chat.agent=reply.agent AND chat.workspace=owner.workspace AND chat.archived=0
  WHERE ${pendingReplies} AND reply.agent=?2
  UNION ALL
  SELECT task.id,'incoming',receipt.occurred,
    (SELECT body FROM messages WHERE task=task.id AND thread=chat.id AND role='assistant' ORDER BY rowid LIMIT 1),
    NULL,NULL,task.id,chat.id,receipt.topic,receipt.reference,NULL,NULL
  ${incoming} AND task.agent=?2
  UNION ALL
  SELECT event.id,CASE WHEN signal.trigger='started' THEN 'meeting.started' ELSE 'meeting.ended' END,
    event.received,m.title,NULL,NULL,NULL,NULL,NULL,NULL,NULL,${signalDeadline}
  ${openRecordingSignals} AND event.agent=?2`;

type DueSignals={agent:string;count:number;incoming:number};

function signal(db:Database,{id,kind,at,note,item,itemKind,answer,task,thread,topic,reference,deadline}:SignalRow,now:number):InboxSignal {
  if (kind==="meeting.started" || kind==="meeting.ended") {
    return recordingSignal(db,{id,kind,at,note,...deadline!==null && deadline<=now && {transcriptTimeout:true}});
  }
  if (kind==="reminder") return {id,kind,at,note};
  if (kind==="reply" && item && (itemKind==="question" || itemKind==="suggestion")) return {id,kind,at,note,item,itemKind,answer,task,thread};
  if (kind==="incoming" && task && thread && note) {
    const {service,key,ref}=reference ? JSON.parse(reference) : {ref:null};
    return {id,kind,at,note,task,thread,topic,reference:ref,service,key};
  }
  throw new Error("Invalid event");
}

function referenceData(event:TaskSignal) {
  const common={at:new Date(event.at).toISOString(),note:event.note};
  if (event.kind==="incoming") return {...common,kind:event.kind,topic:event.topic,reference:event.reference};
  if (event.kind!=="reply") return {...common,kind:event.kind,...recordingData(event)};
  return {...common,kind:event.kind,item_kind:event.itemKind,answer:event.answer,dismissed:event.answer===null};
}

type EventData=ReturnType<typeof referenceData>;
const nullableText=(value:unknown)=>value===null || typeof value==="string";
const dateText=(value:unknown)=>typeof value==="string" && Number.isFinite(Date.parse(value));

function validEvent(value:unknown):value is EventData {
  if (!value || typeof value!=="object" || Array.isArray(value)) return false;
  const event=value as Record<string,unknown>;
  if (!dateText(event.at) || typeof event.note!=="string") return false;
  switch (event.kind) {
    case "incoming": return nullableText(event.topic) && nullableText(event.reference);
    case "reply": return (event.item_kind==="question" || event.item_kind==="suggestion") &&
      nullableText(event.answer) && event.dismissed===(event.answer===null);
    case "meeting.started": case "meeting.ended":
      return typeof event.meeting_id==="string" && typeof event.recording_id==="string" && dateText(event.started_at) &&
        Number.isFinite(event.from_elapsed_seconds) && (event.to_elapsed_seconds===undefined || Number.isFinite(event.to_elapsed_seconds)) &&
        typeof event.instructions==="string" && (event.transcript_timeout===undefined || event.transcript_timeout===true);
    default: return false;
  }
}

export function storedEvents(raw:string):EventData[] {
  const events:unknown=JSON.parse(raw);
  if (!Array.isArray(events) || !events.length || !events.every(validEvent)) throw new Error("Invalid task events");
  return events;
}

export class InboxSignals {
  constructor(private db:Database,private workspace:string,private reminders:Reminders) {}

  related(agent:string,events:InboxSignal[]) {
    const ids=events.filter(event=>event.kind!=="reply" && event.kind!=="reminder").map(event=>event.id);
    return relatedTasks(this.db,this.workspace,agent,ids);
  }

  due(now:number) {
    return this.db.query<DueSignals, [string,number]>(`SELECT agent,count(*) AS count,sum(external) AS incoming FROM (
      SELECT owner.id agent,reply.updated at,0 external ${replies} WHERE ${pendingReplies} AND owner.paused=0
      UNION ALL SELECT owner.id,receipt.occurred,1 ${incoming} AND owner.paused=0
      UNION ALL SELECT owner.id,event.received,0 ${openRecordingSignals} AND owner.paused=0 AND coalesce(${signalDeadline},0)<=?2
    ) WHERE at<=?2 GROUP BY agent ORDER BY min(at),agent`).all(this.workspace,now);
  }

  list(agent:string,offset:number,limit:number,includeTasks=true,dueBy?:number) {
    const now=dueBy ?? Date.now();
    return this.db.query<SignalRow, [string,string,number,number,number|null,number]>(`SELECT * FROM (${signals})
      WHERE (deadline IS NULL OR deadline<=?6) AND (?5 IS NULL OR kind<>'reminder' AND at<=?5) ${includeTasks ? "" : "AND kind<>'incoming'"}
      ORDER BY at,id LIMIT ?3 OFFSET ?4`)
      .all(this.workspace,agent,limit,offset,dueBy ?? null,now).map(row=>signal(this.db,row,now));
  }

  select(agent:string,ids:string[],scope:"delivery"|"history"="delivery") {
    const now=Date.now();
    const query=this.db.query<SignalRow, [string,string,string,number|null]>(`SELECT * FROM (${signals}) WHERE id=?3
      AND (?4 IS NULL OR deadline IS NULL OR deadline<=?4)`);
    return ids.map(id=>{
      const rows=query.all(this.workspace,agent,id,scope==="history" ? null : now);
      if (rows.length!==1) throw new Error("Event unavailable");
      return signal(this.db,rows[0]!,now);
    });
  }

  take(agent:string,events:TaskSignal[]) {
    if (!events.length || events.some(event=>!["reply","incoming","meeting.started","meeting.ended"].includes(event.kind))) throw new Error("Invalid task events");
    this.close(agent,events);
    return JSON.stringify(events.map(referenceData));
  }

  attach(agent:string,task:string,events:TaskSignal[]) {
    this.db.transaction(()=>{
      this.attachToRun(agent,task,this.take(agent,events));
      linkSignals(this.db,task,events);
    })();
  }

  attachToRun(agent:string,task:string,data:string) {
    // Copy the payload unchanged. Validate in forRun so one bad task cannot roll back dispatch for every agent.
    const inserted=this.db.run<[string,string,string]>(`INSERT INTO task_event_inputs(task,runNumber,events)
      SELECT id,runNumber,? FROM tasks WHERE id=? AND agent=? AND status='pending' AND runMode='manual'`,[data,task,agent]);
    if (!inserted.changes) throw new Error("Task unavailable");
  }

  forRun(task:Task):EventData[]|undefined {
    if (task.runMode!=="manual") return;
    const input=this.db.query<{events:string}, [string,string,string,number]>(`SELECT input.events FROM task_event_inputs input
      JOIN tasks current ON current.id=input.task AND current.runNumber=input.runNumber JOIN agents owner ON owner.id=current.agent
      WHERE owner.workspace=? AND current.agent=? AND current.id=? AND current.revision=? AND current.status='running' AND current.runMode='manual'`)
      .get(this.workspace,task.agent,task.id,task.revision);
    return input ? storedEvents(input.events) : undefined;
  }

  reportEvents(agent:string,id:string) {
    const target=reportTarget(this.db,this.workspace,agent,id);
    if (target.duplicate!==undefined) return [];
    return this.select(agent,target.ids).map(event=>{
      if (event.kind!=="meeting.ended") throw new Error("Meeting event unavailable");
      return event;
    });
  }

  report(agent:string,id:string,approved:RecordingSignal[],create:()=>{item_id:string;duplicate:boolean}) {
    return this.db.transaction(()=>{
      const target=reportTarget(this.db,this.workspace,agent,id);
      if (target.duplicate!==undefined) return {item_id:target.duplicate,duplicate:true};
      if (!approved.length || !Bun.deepEquals(this.select(agent,target.ids),approved,true)) throw new Error("Events changed");
      const item=create();
      const now=Date.now();
      for (const event of target.ids) {
        if (!this.db.run<[number|null,string|null,string]>("UPDATE recording_signals SET handled=?,report=? WHERE event=? AND handled IS NULL",[now,item.item_id,event]).changes) {
          throw new Error("Event unavailable");
        }
      }
      return item;
    })();
  }

  close(agent:string,approved:InboxSignal[],scope:"delivery"|"history"="delivery") {
    const now=Date.now();
    const ids=approved.map(event=>event.id);
    this.db.transaction(()=>{
      const events=this.select(agent,ids,scope);
      if (!Bun.deepEquals(events,approved,true)) throw new Error("Events changed");
      for (const event of events) {
        if (event.kind==="reminder") this.reminders.cancel(agent,[event.id]);
        else if (event.kind==="incoming") {
          const decided=this.db.run<[number,string]>("INSERT INTO intake_decisions(task,handled) SELECT task,? FROM intake_items WHERE task=?",[now,event.task]).changes ||
            this.db.run<[number,string]>("UPDATE schedule_results SET handled=? WHERE task=? AND handled IS NULL",[now,event.task]).changes;
          if (!decided) throw new Error("Event unavailable");
        }
        else if (event.kind!=="reply") {
          if (!this.db.run<[number|null,string]>("UPDATE recording_signals SET handled=? WHERE event=? AND handled IS NULL",[now,event.id]).changes) throw new Error("Event unavailable");
        }
        else if (!this.db.run<[number|null,string,string]>(`UPDATE agent_items SET handled=? WHERE responseEvent=? AND agent=? AND handled IS NULL`,
          [now,event.id,agent]).changes) throw new Error("Event unavailable");
      }
    })();
    return {closed:ids};
  }
}
