import type { Database } from "bun:sqlite";
import type { PreparationEvent, PreparationSlot } from "../contract/calendar";
import { calendarLookback, calendarRule, type PendingOccurrence } from "../contract/calendar-signals";
import type { CalendarProvider } from "../contract/calendar-selection";
import type { Schedule, Task } from "../contract/tasks";
import { recentSummaries } from "./review-meetings";
import { enqueueScheduledTask } from "./schedules";
import type { TaskModels } from "./task-models";

const active = `FROM schedules s JOIN agents a ON a.id=s.agent
  WHERE a.workspace=? AND s.trigger='preparation' AND s.enabled=1 AND a.paused=0`;

export class MeetingPreparations {
  constructor(private db: Database, private workspace: string, private models:TaskModels) {}

  enabled() {
    return !!this.db.query<{"1":number}, [string]>(`SELECT 1 ${active} LIMIT 1`).get(this.workspace);
  }

  dispatch(slots: PreparationSlot[], now = Date.now()) {
    if (!slots.length) return 0;
    return this.db.transaction(() => {
      const schedules = this.db.query<Schedule, [string]>(`SELECT s.* ${active}`).all(this.workspace);
      const exists = this.db.query<{"1":number}, [string,string,number]>("SELECT 1 FROM task_events WHERE schedule=? AND event=? AND start=? AND phase=''");
      const link = this.db.query<never, [string,string,string,number,string]>("INSERT INTO task_events(task,schedule,event,start,series) VALUES (?,?,?,?,?)");
      let count = 0;
      for (const schedule of schedules) {
        for (const {event, start, series} of slots) {
          if (exists.get(schedule.id, event, start)) continue;
          const id = enqueueScheduledTask(this.db, this.models, schedule, now);
          link.run(id, schedule.id, event, start, series);
          count++;
        }
      }
      return count;
    })();
  }

  next(excludeAgent?:string): (PendingOccurrence & {id:string;revision:number}) | undefined {
    type Row = PreparationSlot & {id:string;revision:number;raw:string|null;since:number|null;provider:CalendarProvider|null};
    const row = this.db.query<Row, [string,string|null,number]>(`SELECT t.id,t.revision,e.event,e.start,e.series,s.calendarRule AS raw,c.provider,e.watchSince AS since
      FROM tasks t JOIN task_events e ON e.task=t.id JOIN agents a ON a.id=t.agent
      JOIN schedules s ON s.id=e.schedule LEFT JOIN calendar_signals c ON c.task=t.id
      WHERE a.workspace=? AND a.paused=0 AND t.status='pending' AND t.thread IS NULL
      AND t.runMode='automatic' AND (?2 IS NULL OR t.agent<>?2) AND NOT EXISTS (SELECT 1 FROM held_tasks WHERE task=t.id)
      AND (c.retryAt IS NULL OR c.retryAt<=?3) ORDER BY e.start,t.rowid LIMIT 1`).get(this.workspace,excludeAgent ?? null,Date.now());
    if (!row) return;
    const {raw,provider,since,...slot}=row;
    if (!provider) return slot;
    const rule=calendarRule(JSON.parse(raw ?? "null"));
    const expires=rule.eventAt==="end" ? undefined : rule.eventAt==="start" ? slot.start+calendarLookback : slot.start;
    return {...slot,provider,rule,expires,since:since ?? undefined};
  }

  pending({id,revision}:{id:string;revision:number}) {
    return !!this.db.query<{"1":number}, [string,number,string]>(`SELECT 1 FROM tasks t JOIN agents a ON a.id=t.agent
      WHERE t.id=? AND t.revision=? AND a.workspace=? AND a.paused=0 AND t.status='pending' AND t.thread IS NULL
      AND NOT EXISTS (SELECT 1 FROM held_tasks WHERE task=t.id)`).get(id,revision,this.workspace);
  }

  context(task: Task, item: PreparationEvent) {
    if (!this.db.query<{"1":number}, [string,string,string,string,number,string]>(`SELECT 1 ${active} AND s.agent=? AND s.id IN
      (SELECT schedule FROM task_events WHERE task=? AND event=? AND start=? AND series=?)`)
      .get(this.workspace, task.agent, task.id, item.event, item.start, item.series)) {
      throw new Error("会議前の予定が変更されたため、送信しませんでした。");
    }
    const rows = !item.series ? [] : this.db.query<{id:string; start:number; version:string; summary:string}, [string,string,number]>(`
      SELECT meeting.id,link.start,version.id AS version,version.body AS summary FROM calendar_links link
      JOIN meetings meeting ON meeting.id=link.meeting LEFT JOIN meeting_info info ON info.meeting=meeting.id
      JOIN documents doc ON doc.meeting=meeting.id AND doc.kind='summary'
      JOIN document_versions version ON version.id=doc.current
      WHERE meeting.workspace=? AND coalesce(info.trashed,0)=0 AND link.series<>'' AND link.series=?
        AND link.end<=? AND trim(version.body)<>'' ORDER BY link.start DESC`)
      .iterate(this.workspace, item.series, Date.now());
    const summaries = recentSummaries(this.db,rows,3);
    return {title: item.title, start: item.start, end: item.end, summaries};
  }
}
