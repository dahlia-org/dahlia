import type { Database } from "bun:sqlite";
import { eventGroups, type AgentEvent, type AgentEventKind, type EventPage, type EventQuery } from "../contract/agent-events";
import { taskWaitFields } from "./task-wait-fields";

const pageSize=50;
const retention=30*86400000;
const sources=`LEFT JOIN tasks t ON t.id=event.id AND t.agent=event.agent
    LEFT JOIN agent_items reply ON reply.responseEvent=event.id AND reply.agent=event.agent
    LEFT JOIN intake_decisions decision ON decision.task=t.id
    LEFT JOIN recording_signals signal ON signal.event=event.id`;
function retained(cutoff:"?1"|"?3") {
  return `(event.received>=${cutoff} OR signal.event IS NOT NULL AND (signal.handled IS NULL OR signal.handled>=${cutoff})
    OR reply.id IS NOT NULL AND (reply.handled IS NULL OR reply.handled>=${cutoff})
    OR event.kind IN ('mail','slack','external') AND (decision.handled>=${cutoff} OR
      decision.handled IS NULL AND t.status='completed' AND t.notice='suggestion' AND t.resolution IS NULL))`;
}

export function recordAgentEvent(db:Database,id:string,agent:string,kind:AgentEventKind,received:number) {
  db.run("INSERT INTO agent_events(id,agent,kind,received) VALUES(?,?,?,?)",[id,agent,kind,received]);
}

export function expireAgentEvents(db:Database,now:number) {
  db.run(`DELETE FROM agent_events WHERE id IN (SELECT event.id FROM agent_events event ${sources}
    WHERE event.received<?1 AND NOT coalesce(${retained("?1")},0))`,[now-retention]);
}

export function agentEvents(db:Database,workspace:string,{agent,filter="all",before}:EventQuery,now=Date.now()):EventPage {
  const params:(string|number)[]=[workspace,agent,now-retention];
  const where=["owner.workspace=?","event.agent=?",retained("?3"),"coalesce(info.trashed,0)=0"];
  if (filter!=="all") {
    if (!Object.hasOwn(eventGroups,filter)) throw new Error("Invalid event filter");
    const kinds=eventGroups[filter];
    where.push(`event.kind IN (${kinds.map(()=>"?").join(",")})`);
    params.push(...kinds);
  }
  if (before) {
    where.push(`(event.received,event.id)<(SELECT received,id FROM agent_events WHERE agent=? AND id=?)`);
    params.push(agent,before);
  }
  const events=db.query<AgentEvent,(string|number)[]>(`SELECT event.id,event.received,event.kind,t.runMode,t.status,t.notice,${taskWaitFields},
      coalesce(reply.handled,decision.handled,signal.handled) AS handled,
      CASE WHEN recording.batch_completed_at IS NULL AND signal.handled IS NULL THEN signal.wait_until END AS transcriptDeadline,
      (reply.id IS NOT NULL AND reply.handled IS NULL OR signal.event IS NOT NULL AND signal.handled IS NULL) AS pendingSignal,
      coalesce(reply.title,meeting.title,CASE WHEN event.kind IN ('mail','slack','external') THEN
        (SELECT substr(message.body,1,500) FROM messages message WHERE message.task=t.id AND message.role='assistant' ORDER BY message.rowid LIMIT 1) END,
        (SELECT substr(message.body,1,100) FROM messages message WHERE message.task=t.id AND message.role='user' ORDER BY message.rowid LIMIT 1),
        substr(t.prompt,1,100)) AS title
    FROM agent_events event JOIN agents owner ON owner.id=event.agent
    ${sources}
    LEFT JOIN recordings recording ON recording.id=signal.recording
    LEFT JOIN meetings meeting ON meeting.id=recording.meeting AND meeting.workspace=owner.workspace
    LEFT JOIN meeting_info info ON info.meeting=meeting.id
    WHERE ${where.join(" AND ")} ORDER BY event.received DESC,event.id DESC LIMIT ?`).all(...params,pageSize+1);
  const next=events.length>pageSize ? events[pageSize-1]!.id : undefined;
  return {events:events.slice(0,pageSize).map(({transcriptDeadline,...event})=>({
    ...event,waiting:!!event.waiting,pendingSignal:!!event.pendingSignal,
    ...transcriptDeadline && transcriptDeadline>now && {transcriptDeadline},
  })),next};
}
