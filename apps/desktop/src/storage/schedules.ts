import type { Database } from "bun:sqlite";
import type { TaskModels } from "./task-models";
import type { ModelChoice } from "../contract/provider";
import type { Schedule, ScheduleInput } from "../contract/tasks";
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
  if (input.name !== undefined && (typeof input.name !== "string" || input.name.length > 80 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(input.name))) {
    throw new Error("予定名は80文字以内の1行で入力してください。");
  }
  return nextRun(input, now);
}

export function insertSchedule(db: Database, input: ScheduleInput, now: number) {
  const due = validateSchedule(input, now);
  const id = crypto.randomUUID();
  db.transaction(()=>{
    db.run("INSERT INTO schedules(id,agent,trigger,minutes,prompt,due,name,calendarRule) VALUES (?,?,?,?,?,?,?,?)",
      [id, input.agent, input.trigger, due === null ? 0 : input.minutes, input.prompt, due, input.name?.trim() ?? "",timing(input)]);
    resetClock(db,id,input.trigger,due,now);
  })();
  return id;
}

export function enqueueScheduledTask(db: Database, models:TaskModels, schedule: Schedule, now: number,
  {meeting,runNow,destination,kind}:{meeting?:string;runNow?:boolean;destination?:ModelChoice;kind?:AgentEventKind}={}) {
  const id = crypto.randomUUID();
  db.run("INSERT INTO tasks(id,agent,prompt,meeting,created) VALUES (?,?,?,?,?)",[id,schedule.agent,schedule.prompt,meeting ?? null,now]);
  db.run("INSERT INTO task_schedules(task,schedule) VALUES (?,?)", [id, schedule.id]);
  models.pin(id,schedule.agent,destination);
  recordAgentEvent(db,id,schedule.agent,runNow ? "run" : kind ?? scheduledEvent(schedule.trigger),now);
  return id;
}

export function replaceSchedule(db: Database, previous: Schedule, input?: ScheduleInput, now = Date.now()) {
  const {id, agent} = previous;
  db.transaction(() => {
    if (input) {
      const due = validateSchedule(input, now);
      if (input.name !== undefined && input.name.trim() !== previous.name) {
        db.run("UPDATE schedules SET name=? WHERE id=? AND agent=?", [input.name.trim(), id, agent]);
      }
      const minutes = due === null ? 0 : input.minutes;
      const rule = timing(input);
      const retimed = input.trigger !== previous.trigger || minutes !== previous.minutes || rule !== timing(previous);
      if (retimed) resetClock(db,id,input.trigger,due,now);
      if (!retimed && input.prompt === previous.prompt) return;
      db.run("DELETE FROM recording_deliveries WHERE schedule=?",[id]);
      db.run("UPDATE schedules SET trigger=?,minutes=?,prompt=?,due=?,calendarRule=? WHERE id=? AND agent=?",
        [input.trigger, minutes, input.prompt, retimed ? due : previous.due, rule, id, agent]);
    }
    db.run(`UPDATE tasks SET status='cancelled',error='' WHERE status='pending' AND thread IS NULL
      AND id IN (SELECT task FROM task_schedules WHERE schedule=?)`, [id]);
    if (input) db.run("UPDATE task_schedules SET schedule=NULL WHERE schedule=?", [id]);
    else db.run("DELETE FROM schedules WHERE id=? AND agent=?", [id, agent]);
  })();
}
