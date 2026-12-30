import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../contract/appearance";
import type { PreparationEvent } from "../contract/calendar";
import type { CalendarProvider } from "../contract/calendar-selection";
import { matchesCalendarEvent, calendarRule, type CalendarEvent, type SignalOccurrence, type SignalSnapshot } from "../contract/calendar-signals";
import type { Task } from "../contract/tasks";
import { agendaNote, dueAgendas, meetingNote } from "./calendar-agenda";
import { revokeCalendarTask } from "./calendar-revocation";
import { readSchedule, type ScheduleRow } from "./schedule-row";
import { enqueueScheduledTask } from "./schedules";
import type { TaskModels } from "./task-models";

const sources = `FROM schedules s JOIN agents a ON a.id=s.agent WHERE a.workspace=? AND s.trigger='calendar'`;
const active = `${sources} AND s.enabled=1 AND a.paused=0`;
const required = `AND ((s.enabled=1 AND a.paused=0) OR EXISTS (
      SELECT 1 FROM task_schedules link JOIN task_events e ON e.task=link.task JOIN tasks t ON t.id=e.task
      WHERE link.schedule=s.id AND t.status='pending' AND t.thread IS NULL))`;
type Pending = {task:string;provider:CalendarProvider;event:string;start:number;series:string;calendarRule:string};
const key = ({event,start,provider}:Pick<SignalOccurrence,"event"|"start"|"provider">) => JSON.stringify([provider ?? "mac",event,start]);
const invitationKey = (entry:SignalOccurrence) => JSON.stringify([entry.provider ?? "mac",entry.series || entry.event]);
const kinds = {start:"calendarStart",before:"beforeMeeting",end:"calendarEnd",invitation:"calendarInvitation"} as const;
type Watch = {since:number;until:number|null;known:string|null};

export class CalendarSignals {
  constructor(private db:Database,private workspace:string,private models:TaskModels) {}

  needsSnapshot() {
    return !!this.db.query<{"1":number}, [string]>(`SELECT 1 ${sources} ${required} LIMIT 1`).get(this.workspace);
  }

  needsEventWindow() {
    return !!this.db.query<{"1":number}, [string]>(`SELECT 1 ${sources} ${required} AND json_extract(s.calendarRule,'$.eventAt') IS NOT NULL LIMIT 1`).get(this.workspace);
  }

  dispatch(snapshot:SignalSnapshot,now:number,language:DisplayLanguage) {
    return this.db.transaction(()=>{
      const entries = new Map(snapshot.entries.map(entry=>[key(entry),entry]));
      let changes = this.reconcile(entries,snapshot.missing,now);
      const schedules = this.db.query<ScheduleRow, [string]>(`SELECT s.* ${active}`).all(this.workspace).map(readSchedule);
      const exists = this.db.query<{"1":number}, [string,string]>("SELECT 1 FROM calendar_signals WHERE schedule=? AND occurrence=?");
      const link = this.db.query<never, [string,string,string,string,string|null,string|null]>("INSERT INTO calendar_signals(task,schedule,occurrence,note,provider,calendarPage) VALUES(?,?,?,?,?,?)");
      const eventExists = this.db.query<{"1":number}, [string,string,number,string]>("SELECT 1 FROM task_events WHERE schedule=? AND event=? AND start=? AND phase=?");
      const eventLink = this.db.query<never, [string,string,string,number,string,string,number|null]>("INSERT INTO task_events(task,schedule,event,start,series,phase,watchSince) VALUES(?,?,?,?,?,?,?)");
      for (const schedule of schedules) {
        const rule = schedule.calendar!;
        for (const agenda of dueAgendas(rule,now)) {
          if (exists.get(schedule.id,agenda.key)) continue;
          const note = agendaNote(agenda,rule,[...entries.values()],now,!!snapshot.missing.length,language);
          const task = enqueueScheduledTask(this.db,this.models,schedule,now,{kind:agenda.kind});
          link.run(task,schedule.id,agenda.key,note,null,null);
          changes++;
        }
        const {eventAt}=rule;
        if (!rule.leadHours && !eventAt) continue;
        const watch=eventAt ? this.db.query<Watch,[string]>("SELECT since,until,known FROM calendar_watches WHERE schedule=?").get(schedule.id) : null;
        if (eventAt && !watch) continue;
        let baseline:{until:number;known:Set<string>} | undefined;
        if (eventAt==="invitation" && watch) {
          // A partial read or the moving edge of the search window must not create new invitations.
          if (snapshot.missing.length || !snapshot.until || (snapshot.observedAt ?? now)<watch.since ||
              (watch.until!==null && snapshot.until<=watch.until)) continue;
          const ids=new Set(snapshot.entries.map(invitationKey));
          this.db.run<[number,string,string]>("UPDATE calendar_watches SET until=?,known=? WHERE schedule=?",
            [snapshot.until,JSON.stringify([...ids]),schedule.id]);
          if (!watch.known || !watch.until) continue;
          baseline={until:watch.until,known:new Set<string>(JSON.parse(watch.known))};
        }
        for (const [occurrence,entry] of entries) {
          if (!matchesCalendarEvent(entry,rule,now,watch?.since)) continue;
          if (eventAt==="invitation") {
            if (!baseline || entry.start>=baseline.until || baseline.known.has(invitationKey(entry))) continue;
          }
          const phase=eventAt ? `${eventAt}:${entry.provider ?? "mac"}` : "";
          const identity=eventAt==="invitation" ? `invitation:${invitationKey(entry)}` : `${phase}${occurrence}`;
          if (exists.get(schedule.id,identity) || eventExists.get(schedule.id,entry.event,entry.start,phase)) continue;
          const task = enqueueScheduledTask(this.db,this.models,schedule,now,{kind:eventAt ? kinds[eventAt] : "beforeMeeting"});
          link.run(task,schedule.id,identity,meetingNote(entry,language,eventAt),entry.provider ?? "mac",entry.calendarPage ?? null);
          eventLink.run(task,schedule.id,entry.event,entry.start,entry.series,phase,eventAt==="end" ? watch!.since : null);
          changes++;
        }
      }
      return changes;
    })();
  }

  private reconcile(entries:Map<string,SignalOccurrence>,missing:CalendarProvider[],now:number) {
    const pending = this.db.query<Pending, [string]>(`SELECT e.task,c.provider,e.event,e.start,e.series,s.calendarRule
      FROM task_events e JOIN calendar_signals c ON c.task=e.task JOIN tasks t ON t.id=e.task JOIN agents a ON a.id=t.agent
      JOIN task_schedules link ON link.task=e.task JOIN schedules s ON s.id=link.schedule
      WHERE a.workspace=? AND t.status='pending' AND t.thread IS NULL`).all(this.workspace);
    let revoked = 0;
    for (const slot of pending) {
      const item = entries.get(key(slot));
      const rule=calendarRule(JSON.parse(slot.calendarRule));
      // A cached snapshot cannot expire an end trigger. Recheck the occurrence before delivery.
      if (rule.eventAt==="end") continue;
      if (!item && missing.includes(slot.provider) && (rule.eventAt || slot.start>now)) continue;
      if (item && item.series===slot.series && matchesCalendarEvent(item,rule,now)) continue;
      revokeCalendarTask(this.db,slot.task);
      revoked++;
    }
    return revoked;
  }

  defer(id:string,retryAt:number) {
    this.db.run<[number,string]>("UPDATE calendar_signals SET retryAt=? WHERE task=?",[retryAt,id]);
  }

  cancel(id:string) {
    this.db.transaction(()=>revokeCalendarTask(this.db,id))();
  }

  reference(agent:string,task:string) {
    return this.db.query<{provider:CalendarProvider;calendarPage:string}, [string,string,string]>(`
      SELECT c.provider,c.calendarPage FROM calendar_signals c JOIN tasks t ON t.id=c.task JOIN agents a ON a.id=t.agent
      WHERE a.workspace=? AND a.id=? AND t.id=? AND c.calendarPage IS NOT NULL AND c.provider IS NOT NULL`)
      .get(this.workspace,agent,task);
  }

  context(task:Task,item?:PreparationEvent) {
    if (task.thread || task.runMode!=="automatic") return;
    const signal = this.db.query<{note:string;eventAt:CalendarEvent|null;since:number|null;valid:number;event:string|null;start:number;series:string}, [string,string,string]>(`
      SELECT c.note,e.watchSince AS since,json_extract(s.calendarRule,'$.eventAt') AS eventAt,s.id IS NOT NULL AND s.enabled=1 AND s.trigger='calendar' AND a.paused=0 AS valid,e.event,e.start,e.series
      FROM calendar_signals c JOIN tasks t ON t.id=c.task JOIN agents a ON a.id=t.agent
      LEFT JOIN task_events e ON e.task=t.id LEFT JOIN task_schedules link ON link.task=t.id
      LEFT JOIN schedules s ON s.id=link.schedule AND s.id=c.schedule AND s.agent=t.agent
      WHERE a.workspace=? AND t.agent=? AND t.id=?`).get(this.workspace,task.agent,task.id);
    if (!signal) return;
    if (!signal.valid || (signal.eventAt==="end" && (!item || signal.since===null || item.end<signal.since)) ||
        (signal.event!==null && (!item || item.event!==signal.event || item.start!==signal.start || item.series!==signal.series))) {
      throw new Error("カレンダーの予定または共有設定が変わったため、送信しませんでした。");
    }
    return {note:signal.note,occurredAt:task.created,eventAt:signal.eventAt ?? undefined};
  }
}
