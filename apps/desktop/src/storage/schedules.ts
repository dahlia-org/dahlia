import { automation } from "./schedule-row";
import type { Database } from "bun:sqlite";
import type { TaskModels } from "./task-models";
import type { ModelChoice } from "../contract/provider";
import { validateScheduleName, type Schedule, type ScheduleInput } from "../contract/tasks";
import { nextRun, resetClock } from "./schedule-clock";
import { validatePrompt } from "./task-replies";
import { scheduledEvent, type AgentEventKind } from "../contract/agent-events";
import { calendarRule } from "../contract/calendar-signals";
import { enqueueAutomation } from "./inbox-signals";

export { nextRun };

function timing(input:ScheduleInput) {
  return input.trigger === "calendar" ? JSON.stringify(calendarRule(input.calendar)) : null;
}

export function validateSchedule(input: ScheduleInput, now: number) {
  validatePrompt(input.prompt);
  validateScheduleName(input.name);
  return nextRun(input, now);
}

export function insertTemplateSchedule(db:Database,input:ScheduleInput,now:number) {
  if ("modelOverride" in input || "route" in input) throw new Error("新規 Bot の予定を確認してください。");
  return insertSchedule(db,input,now);
}

export function insertSchedule(db: Database, input: ScheduleInput, now: number,homeContext=1) {
  const due = validateSchedule(input, now);
  const id = crypto.randomUUID();
  db.transaction(()=>{
    db.run<[string,string,string,number,string,number|null,string,string|null,string|null,number,number]>("INSERT INTO schedules(id,agent,trigger,minutes,prompt,due,name,calendarRule,automation,enabled,homeContext) VALUES (?,?,?,?,?,?,?,?,?,?,?)",
      [id, input.agent, input.trigger, due === null ? 0 : input.minutes, input.prompt, due, input.name?.trim() ?? "",timing(input),automation(input),Number(!input.needsModel),homeContext]);
    resetClock(db,id,input.trigger,due,now);
  })();
  return id;
}

export function enqueueScheduledTask(db: Database, models:TaskModels, schedule: Schedule, now: number,
  {meeting,runNow,destination,kind}:{meeting?:string;runNow?:boolean;destination?:ModelChoice;kind?:AgentEventKind}={}) {
  const id=enqueueAutomation(db,runNow ? "run" : kind ?? scheduledEvent(schedule.trigger),schedule,now,schedule.homeContext===1,meeting);
  db.run<[string,string]>("INSERT INTO task_schedules(task,schedule) VALUES (?,?)",[id,schedule.id]);
  models.pin(id,schedule.agent,destination);
  return id;
}

export function replaceSchedule(db: Database, previous: Schedule, input?: ScheduleInput, now = Date.now()) {
  const {id, agent} = previous;
  db.transaction(() => {
    if (input) {
      const due = validateSchedule(input, now);
      if (input.name !== undefined && input.name.trim() !== previous.name) {
        db.run<[string,string,string]>("UPDATE schedules SET name=? WHERE id=? AND agent=?", [input.name.trim(), id, agent]);
      }
      const minutes = due === null ? 0 : input.minutes;
      const rule = timing(input);
      const retimed = input.cron!==previous.cron || input.trigger !== previous.trigger || minutes !== previous.minutes || rule !== timing(previous);
      if (retimed) resetClock(db,id,input.trigger,due,now);
      const settings=automation(input);
      if (!retimed && input.prompt === previous.prompt) {
        if (settings!==automation(previous)) db.run<[string|null,number,string]>(
          "UPDATE schedules SET automation=?,enabled=? WHERE id=?",[settings,Number(previous.enabled && !input.needsModel),id]);
        return;
      }
      db.run<[string]>("DELETE FROM recording_deliveries WHERE schedule=?",[id]);
      db.run<[string,number,string,number|null,string|null,string|null,number,string,string]>("UPDATE schedules SET trigger=?,minutes=?,prompt=?,due=?,calendarRule=?,automation=?,enabled=? WHERE id=? AND agent=?",
        [input.trigger, minutes, input.prompt, retimed ? due : previous.due, rule, settings, Number(previous.enabled && !input.needsModel), id, agent]);
    }
    db.run<[string]>(`UPDATE tasks SET status='cancelled',error='' WHERE status='pending' AND thread IS NULL
      AND id IN (SELECT task FROM task_schedules WHERE schedule=?)`, [id]);
    if (input) db.run<[string]>("UPDATE task_schedules SET schedule=NULL WHERE schedule=?", [id]);
    else db.run<[string,string]>("DELETE FROM schedules WHERE id=? AND agent=?", [id, agent]);
  })();
}
