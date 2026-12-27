import { automation, missingRecipient, readAutomation } from "./schedule-row";
import type { Database } from "bun:sqlite";
import type { TaskModels } from "./task-models";
import type { ModelChoice } from "../contract/provider";
import { validateScheduleName, type Schedule, type ScheduleInput } from "../contract/tasks";
import { nextRun, resetClock } from "./schedule-clock";
import { validatePrompt } from "./task-replies";
import { scheduledEvent, type AgentEventKind } from "../contract/agent-events";
import { calendarRule } from "../contract/calendar-signals";
import { recordAgentEvent } from "./agent-events";

export { nextRun };

function timing(input:ScheduleInput) {
  return input.trigger === "calendar" ? JSON.stringify(calendarRule(input.calendar)) : null;
}

export function validateSchedule(input: ScheduleInput, now: number) {
  validatePrompt(input.prompt);
  validateScheduleName(input.name);
  return nextRun(input, now);
}

export function insertSchedule(db: Database, input: ScheduleInput, now: number) {
  const due = validateSchedule(input, now);
  const id = crypto.randomUUID();
  db.transaction(()=>{
    db.run<[string,string,string,number,string,number|null,string,string|null,string|null,number]>("INSERT INTO schedules(id,agent,trigger,minutes,prompt,due,name,calendarRule,automation,enabled) VALUES (?,?,?,?,?,?,?,?,?,?)",
      [id, input.agent, input.trigger, due === null ? 0 : input.minutes, input.prompt, due, input.name?.trim() ?? "",timing(input),automation(input),Number(!missingRecipient(input))]);
    resetClock(db,id,input.trigger,due,now);
  })();
  return id;
}

export function enqueueScheduledTask(db: Database, models:TaskModels, schedule: Schedule, now: number,
  {meeting,runNow,destination,kind}:{meeting?:string;runNow?:boolean;destination?:ModelChoice;kind?:AgentEventKind}={}) {
  const id = crypto.randomUUID();
  db.run<[string,string,string,string|null,number]>("INSERT INTO tasks(id,agent,prompt,meeting,created) VALUES (?,?,?,?,?)",[id,schedule.agent,schedule.prompt,meeting ?? null,now]);
  const saved=db.query<{automation:string|null}, [string,string]>("SELECT automation FROM schedules WHERE id=? AND agent=?").get(schedule.id,schedule.agent);
  if (!saved) throw new Error("スケジュールが見つかりません。");
  db.run<[string,string,string|null]>("INSERT INTO task_schedules(task,schedule,automation) VALUES (?,?,?)",[id,schedule.id,saved.automation]);
  const settings=readAutomation(saved.automation);
  if (settings.route && !settings.destination) throw new Error("このモデルは利用できません。別のモデルを選択してください。");
  models.pin(id,schedule.agent,settings.destination ?? destination);
  recordAgentEvent(db,id,schedule.agent,runNow ? "run" : kind ?? scheduledEvent(schedule.trigger),now);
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
      const retimed = input.trigger !== previous.trigger || minutes !== previous.minutes || rule !== timing(previous);
      if (retimed) resetClock(db,id,input.trigger,due,now);
      const settings=automation(input);
      if (!previous.needsModel && !retimed && input.prompt === previous.prompt && settings===automation(previous)) return;
      db.run<[string]>("DELETE FROM recording_deliveries WHERE schedule=?",[id]);
      db.run<[string,number,string,number|null,string|null,string|null,number,string,string]>("UPDATE schedules SET trigger=?,minutes=?,prompt=?,due=?,calendarRule=?,automation=?,enabled=? WHERE id=? AND agent=?",
        [input.trigger, minutes, input.prompt, retimed ? due : previous.due, rule, settings, Number(previous.enabled && !missingRecipient(input)), id, agent]);
    }
    db.run<[string]>(`UPDATE tasks SET status='cancelled',error='' WHERE status='pending' AND thread IS NULL
      AND id IN (SELECT task FROM task_schedules WHERE schedule=?)`, [id]);
    if (input) db.run<[string]>("UPDATE task_schedules SET schedule=NULL WHERE schedule=?", [id]);
    else db.run<[string,string]>("DELETE FROM schedules WHERE id=? AND agent=?", [id, agent]);
  })();
}
