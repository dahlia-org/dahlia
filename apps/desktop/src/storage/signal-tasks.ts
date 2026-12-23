import type { Database } from "bun:sqlite";
import type { TaskSignal } from "../contract/inbox-items";
import type { RelatedTask } from "../contract/tasks";

export function migrateSignalTasks(db: Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS signal_tasks(
      event TEXT PRIMARY KEY NOT NULL REFERENCES agent_events(id) ON DELETE CASCADE,
      task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      queued TEXT REFERENCES worker_queue(runId) ON DELETE CASCADE
    );
    CREATE INDEX IF NOT EXISTS pending_signal_tasks ON signal_tasks(queued) WHERE queued IS NOT NULL;
    CREATE INDEX IF NOT EXISTS signal_tasks_by_task ON signal_tasks(task);
    CREATE INDEX IF NOT EXISTS intake_topic ON intake_items(source,topic) WHERE topic IS NOT NULL;
    PRAGMA user_version=72`))();
}

export function linkSignals(db: Database, task: string, events: TaskSignal[], queued: string|null=null) {
  for (const event of events) {
    if (event.kind==="reply" || event.kind==="incoming" && !event.topic?.trim()) continue;
    db.run(`INSERT INTO signal_tasks(event,task,queued) SELECT event.id,t.id,? FROM agent_events event
      JOIN tasks t ON t.agent=event.agent WHERE event.id=? AND t.id=?`,[queued,event.id,task]);
  }
}

const matches=`WITH requested AS (SELECT value AS id FROM json_each(?3)), prior(event,id) AS (
    SELECT current.task,previous.task FROM requested
      JOIN intake_items current ON current.task=requested.id
      JOIN intake_items previous ON previous.source=current.source AND previous.topic=current.topic
      WHERE trim(current.topic)<>'' AND NOT EXISTS (SELECT 1 FROM intake_decisions WHERE task=current.task)
    UNION ALL
    SELECT current.event,previous.event FROM requested
      JOIN recording_signals current ON current.event=requested.id
      JOIN recordings session ON session.id=current.recording
      JOIN recordings earlier ON earlier.meeting=session.meeting
      JOIN recording_signals previous ON previous.recording=earlier.id AND previous.schedule=current.schedule
  ), candidates AS (
    SELECT DISTINCT prior.event,t.id,t.thread,substr(coalesce(chat.title,t.prompt),1,140) AS title,t.created
    FROM prior JOIN signal_tasks link ON link.event=prior.id AND link.queued IS NULL
    JOIN agent_events original ON original.id=link.event AND (?2 IS NULL OR original.agent=?2)
    JOIN agent_events incoming ON incoming.id=prior.event AND incoming.agent=original.agent
    JOIN tasks t ON t.id=link.task AND t.agent=original.agent AND t.resolution IS NULL
    JOIN threads chat ON chat.id=t.thread AND chat.agent=t.agent AND chat.workspace=?1 AND chat.archived=0
    JOIN agents owner ON owner.id=t.agent AND owner.workspace=chat.workspace
  ) SELECT event,id,thread,title FROM (
    SELECT *,row_number() OVER (PARTITION BY event ORDER BY created DESC,id) AS rank FROM candidates
  ) WHERE rank<=5 ORDER BY event,rank`;

export function relatedTasks(db: Database, workspace: string, agent: string|undefined, ids: string[]) {
  if (!ids.length) return;
  const rows=db.query<RelatedTask & {event:string},[string,string|null,string]>(matches).all(workspace,agent ?? null,JSON.stringify(ids));
  if (!rows.length) return;
  const hints: Record<string,RelatedTask[]>={};
  for (const {event,...task} of rows) (hints[event] ??= []).push(task);
  return hints;
}
