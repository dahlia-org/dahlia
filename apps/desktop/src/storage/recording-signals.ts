import type { Database } from "bun:sqlite";
import type { RecordingSignal } from "../contract/inbox-items";
import { recordAgentEvent } from "./agent-events";

export function migrateRecordingSignals(db:Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS recording_signals(
      event TEXT PRIMARY KEY NOT NULL REFERENCES agent_events(id) ON DELETE CASCADE,
      schedule TEXT NOT NULL, recording TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
      trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')), instructions TEXT NOT NULL,
      handled INTEGER, report TEXT REFERENCES agent_items(id) ON DELETE SET NULL,
      UNIQUE(schedule,recording,trigger)
    );
    CREATE INDEX IF NOT EXISTS recording_signal_group ON recording_signals(recording,trigger,handled);
    PRAGMA user_version=63`))();
}

export function migrateSignalWaits(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('recording_signals') WHERE name='wait_until'").get()) {
      db.exec("ALTER TABLE recording_signals ADD COLUMN wait_until INTEGER");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('recordings') WHERE name='batch_completed_at'").get()) {
      db.exec("ALTER TABLE recordings ADD COLUMN batch_completed_at INTEGER");
    }
    db.exec("PRAGMA user_version=71");
  })();
}

type Subscription={id:string;agent:string;prompt:string;trigger:string;ended:number|null};

export function captureSignals(db:Database,workspace:string,recording:string,trigger:"started"|"finished",received:number,autoTranscribe:boolean) {
  const sources=db.query<Subscription,string[]>(`SELECT s.id,s.agent,s.prompt,s.trigger,r.ended
    FROM schedules s JOIN agents a ON a.id=s.agent JOIN recordings r ON r.id=?1
    JOIN meetings m ON m.id=r.meeting AND m.workspace=a.workspace
    WHERE a.workspace=?2 AND a.paused=0 AND s.enabled=1 AND r.started IS NOT NULL
      AND ((?3='started' AND s.trigger='meetingStarted') OR
        (?3='finished' AND r.status='finished' AND s.trigger IN ('meetingEnded','meetingAfterTranscript')))
      AND NOT EXISTS (SELECT 1 FROM recording_signals WHERE schedule=s.id AND recording=r.id AND trigger=?3)`)
    .all(recording,workspace,trigger);
  const waiting=new Set(sources.filter(source=>source.trigger==="meetingAfterTranscript").map(source=>source.agent));
  for (const source of sources) {
    const event=crypto.randomUUID();
    const deadline=autoTranscribe && waiting.has(source.agent) ? (source.ended ?? received)+86400000 : null;
    recordAgentEvent(db,event,source.agent,trigger,received);
    db.run("INSERT INTO recording_signals(event,schedule,recording,trigger,instructions,wait_until) VALUES(?,?,?,?,?,?)",
      [event,source.id,recording,trigger,source.prompt,deadline]);
  }
}

export const signalDeadline=`CASE WHEN r.batch_completed_at IS NULL THEN signal.wait_until END`;

export const openRecordingSignals=`FROM agent_events event JOIN agents owner ON owner.id=event.agent JOIN recording_signals signal ON signal.event=event.id
  JOIN recordings r ON r.id=signal.recording JOIN meetings m ON m.id=r.meeting AND m.workspace=owner.workspace
  LEFT JOIN meeting_info info ON info.meeting=m.id
  WHERE owner.workspace=?1 AND signal.handled IS NULL AND coalesce(info.trashed,0)=0`;

export function recordingSignal(db:Database,event:Pick<RecordingSignal,"id"|"at"|"kind"|"note"|"transcriptTimeout">):RecordingSignal {
  const row=db.query<{recording:string;meeting:string;started:number;ended:number|null;instructions:string;offset:number},[string]>(`
    SELECT r.id recording,r.meeting,r.started,r.ended,signal.instructions,coalesce((
      SELECT sum((SELECT max(max(coalesce(segment.start_ms,0),coalesce(segment.end_ms,0)))
        FROM transcript_segments segment WHERE segment.revision=t.current_revision))
      FROM recordings prior JOIN transcripts t ON t.recording=prior.id WHERE prior.meeting=r.meeting
        AND (prior.created,prior.rowid)<(r.created,r.rowid)),0) AS offset
    FROM recording_signals signal JOIN recordings r ON r.id=signal.recording WHERE signal.event=?`).get(event.id);
  if (!row) throw new Error("Recording unavailable");
  const {offset,ended,...details}=row;
  const to=event.kind==="meeting.ended" && ended!==null ? Math.ceil((offset+Math.max(0,ended-row.started))/1000) : null;
  return {...event,...details,from:Math.floor(offset/1000),to};
}

export function reportTarget(db:Database,workspace:string,agent:string,id:string) {
  const target=db.query<{recording:string;report:string|null;handled:number|null},string[]>(`SELECT s.recording,s.report,s.handled
    FROM recording_signals s JOIN agent_events e ON e.id=s.event JOIN agents owner ON owner.id=e.agent
    WHERE owner.workspace=? AND e.agent=? AND s.event=? AND s.trigger='finished'`).get(workspace,agent,id);
  if (!target || target.handled!==null && !target.report) throw new Error("Meeting event unavailable");
  if (target.report) return {duplicate:target.report};
  const rows=db.query<{id:string},string[]>(`SELECT e.id FROM recording_signals s JOIN agent_events e ON e.id=s.event
    WHERE e.agent=? AND s.recording=? AND s.trigger='finished' AND s.handled IS NULL ORDER BY e.id`).all(agent,target.recording);
  return {ids:rows.map(row=>row.id)};
}
