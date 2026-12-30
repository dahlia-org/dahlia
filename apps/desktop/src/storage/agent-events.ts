import type { Database } from "bun:sqlite";
import { eventGroups, type AgentEvent, type AgentEventKind, type EventPage, type EventQuery } from "../contract/agent-events";
import { taskWaitFields } from "./task-wait-fields";

const pageSize=50;
const retention=30*86400000;
const sources=`LEFT JOIN tasks t ON t.id=event.id AND t.agent=event.agent
    LEFT JOIN agent_items reply ON reply.responseEvent=event.id AND reply.agent=event.agent
    LEFT JOIN intake_decisions decision ON decision.task=t.id
    LEFT JOIN schedule_results result ON result.task=t.id
    LEFT JOIN recording_signals signal ON signal.event=event.id`;
export function retained(cutoff:"?1"|"?3") {
  return `(event.received>=${cutoff} OR t.status IN ('pending','running') OR signal.event IS NOT NULL AND (signal.handled IS NULL OR signal.handled>=${cutoff})
    OR reply.id IS NOT NULL AND (reply.handled IS NULL OR reply.handled>=${cutoff})
    OR (event.kind IN ('mail','slack','external') OR result.task IS NOT NULL) AND (coalesce(decision.handled,result.handled)>=${cutoff} OR
      coalesce(decision.handled,result.handled) IS NULL AND t.runMode='automatic' AND t.status='completed' AND t.notice='suggestion' AND t.resolution IS NULL))`;
}

export function recordAgentEvent(db:Database,id:string,agent:string,kind:AgentEventKind,received:number) {
  db.run<[string,string,string,number]>("INSERT INTO agent_events(id,agent,kind,received) VALUES(?,?,?,?)",[id,agent,kind,received]);
}

export function expireAgentEvents(db:Database,now:number) {
  db.run<[number]>(`DELETE FROM agent_events WHERE id IN (SELECT event.id FROM agent_events event ${sources}
    WHERE event.received<?1 AND NOT coalesce(${retained("?1")},0))`,[now-retention]);
}

export function agentEvents(db:Database,workspace:string,{agent,filter="all",before}:EventQuery,now=Date.now()):EventPage {
  if (filter!=="all" && !Object.hasOwn(eventGroups,filter)) throw new Error("Invalid event filter");
  const kinds=filter==="all" ? null : JSON.stringify(eventGroups[filter]);
  const events=db.query<AgentEvent, [string,string,number,string|null,string|null,number]>(`SELECT event.id,event.received,event.kind,t.runMode,t.status,t.notice,${taskWaitFields},
      coalesce(reply.handled,decision.handled,result.handled,signal.handled) AS handled,
      CASE WHEN event.kind='mail' THEN (SELECT json_extract(source.connection,'$.service') FROM intake_items item
        JOIN intake_sources source ON source.id=item.source AND source.agent=event.agent WHERE item.task=t.id) END AS mailService,
      CASE WHEN recording.batch_completed_at IS NULL AND signal.handled IS NULL THEN signal.wait_until END AS transcriptDeadline,
      (reply.id IS NOT NULL AND reply.handled IS NULL OR signal.event IS NOT NULL AND signal.handled IS NULL) AS pendingSignal,
      coalesce(reply.title,meeting.title,
        CASE WHEN event.kind IN ('calendarStart','calendarEnd','calendarInvitation') THEN
          (SELECT substr(note,1,100) FROM calendar_signals WHERE task=t.id) END,
        CASE WHEN event.kind IN ('mail','slack','external') THEN
        (SELECT substr(message.body,1,500) FROM messages message WHERE message.task=t.id AND message.role='assistant' ORDER BY message.rowid LIMIT 1) END,
        (SELECT substr(message.body,1,100) FROM messages message WHERE message.task=t.id AND message.role='user' ORDER BY message.rowid LIMIT 1),
        substr(t.prompt,1,100)) AS title
    FROM agent_events event JOIN agents owner ON owner.id=event.agent
    ${sources}
    LEFT JOIN recordings recording ON recording.id=signal.recording
    LEFT JOIN meetings meeting ON meeting.id=recording.meeting AND meeting.workspace=owner.workspace
    LEFT JOIN meeting_info info ON info.meeting=meeting.id
    WHERE owner.workspace=?1 AND event.agent=?2 AND ${retained("?3")} AND coalesce(info.trashed,0)=0
      AND (?4 IS NULL OR event.kind IN (SELECT value FROM json_each(?4)))
      AND (?5 IS NULL OR (event.received,event.id)<(SELECT received,id FROM agent_events WHERE agent=?2 AND id=?5))
    ORDER BY event.received DESC,event.id DESC LIMIT ?6`).all(workspace,agent,now-retention,kinds,before || null,pageSize+1);
  const next=events.length>pageSize ? events[pageSize-1]!.id : undefined;
  return {events:events.slice(0,pageSize).map(({transcriptDeadline,...event})=>({
    ...event,waiting:!!event.waiting,pendingSignal:!!event.pendingSignal,
    ...transcriptDeadline && transcriptDeadline>now && {transcriptDeadline},
  })),next};
}
