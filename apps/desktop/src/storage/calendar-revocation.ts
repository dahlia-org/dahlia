import type { Database } from "bun:sqlite";
import { includesCalendar, type CalendarProvider, type CalendarScope } from "../contract/calendar-selection";

export function revokeCalendarTask(db:Database,id:string) {
  db.run<[string]>("UPDATE task_schedules SET schedule=NULL WHERE task=?",[id]);
  db.run<[string]>("UPDATE tasks SET status='cancelled',error='' WHERE id=? AND status='pending' AND thread IS NULL",[id]);
}

export function revokeCalendarAccess(db:Database,workspace:string,previous:CalendarScope,next:CalendarScope,account?:CalendarProvider) {
  if (account && !includesCalendar(previous.calendarSource,account)) return;
  db.run<[number,string]>(`UPDATE calendar_watches SET since=?,until=NULL,known=NULL WHERE schedule IN
    (SELECT s.id FROM schedules s JOIN agents a ON a.id=s.agent WHERE a.workspace=?)`,[Date.now(),workspace]);
  const removed = (["mac","google"] as const).filter(provider=>{
    if (!includesCalendar(previous.calendarSource,provider)) return false;
    if (!next.calendar || account===provider || !includesCalendar(next.calendarSource,provider)) return true;
    const before=previous.calendarSelection[provider];
    const after=next.calendarSelection[provider];
    return after!==null && (before===null || before.some(id=>!after.includes(id)));
  });
  if (!removed.length) return;
  const rows = db.query<{id:string;provider:CalendarProvider|null}, [string]>(`SELECT t.id,c.provider FROM calendar_signals c
    JOIN tasks t ON t.id=c.task JOIN agents a ON a.id=t.agent JOIN task_schedules link ON link.task=t.id
    WHERE a.workspace=? AND t.thread IS NULL AND link.schedule IS NOT NULL`).all(workspace);
  for (const row of rows) {
    if (!row.provider || removed.includes(row.provider)) revokeCalendarTask(db,row.id);
  }
}
