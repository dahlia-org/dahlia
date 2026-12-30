import { nextCron } from "../schedule-clock";
import { isMeetingSignal, validateScheduleName, weekdays, type ScheduleDraft } from "../../contract/tasks";
import type { DisplayLanguage } from "../../contract/appearance";
import { calendarRule, type CalendarRule } from "../../contract/calendar-signals";
import type { Definition, Source, Timer } from "./definition";

function parseTimer(expression: string): Omit<ScheduleDraft,"prompt"> | undefined {
  if (nextCron(expression)!==null) return {trigger:"cron",minutes:0,cron:expression};
  const text = expression.trim().toLowerCase().replace(/^every hour$/, "1h");
  const interval = /^(?:every\s+)?(\d+(?:\.\d+)?)\s*(m|h|d|minutes?|hours?|days?)$/.exec(text);
  if (interval) {
    const minutes = Number(interval[1]) * (interval[2].startsWith("h") ? 60 : interval[2].startsWith("d") ? 1440 : 1);
    if (Number.isInteger(minutes) && minutes >= 15 && minutes <= 525600) return {trigger:"interval", minutes};
    return;
  }
  const clock = /^(?:every\s+)?([a-z]+)\s+(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/.exec(text);
  if (!clock) return;
  const [, day, hours, minute, period] = clock;
  const trigger = day === "daily" || day === "day" ? "daily" : day === "weekdays" ? "weekday" : weekdays.find(name => name === day);
  let hour = Number(hours);
  if (!trigger || hour > 23 || Number(minute ?? 0) > 59 || period && (hour < 1 || hour > 12)) return;
  if (period) hour = hour % 12 + (period === "pm" ? 12 : 0);
  return {trigger, minutes:hour * 60 + Number(minute ?? 0)};
}

export function packageSchedules(definition: Definition, language: DisplayLanguage) {
  const schedules: ScheduleDraft[] = [];
  const inactive: string[] = [];
  const retained: Source[] = [];
  for (const source of definition.automation.sources) {
    const options = source.options;
    const name = source.name === (source.kind === "calendar" ? "Calendar" : "Meeting") ? {} : {name:source.name};
    const prompt = source.instructions.trim() || (language === "ja" ? "役割と指示に従い、この会議を確認してください。" : "Review this meeting as described in your role.");
    if (source.kind === "calendar" && options.includeSeriesSummaries === true) {
      schedules.push({...name,trigger:"preparation", minutes:0, prompt});
    } else if (source.kind === "calendar") {
      const calendar=calendarRule({leadHours:source.leadHours,dailyAt:source.dailyAt,weeklyAt:options.weeklyAt as string|undefined,
        conditions:options.conditions as CalendarRule["conditions"],weekday:options.weekday as number|undefined,eventAt:options.eventAt as CalendarRule["eventAt"],acceptedOnly:options.acceptedOnly===true});
      const instruction=source.instructions.trim() || (language === "ja" ? "役割に沿ってカレンダーの予定を確認してください。" : "Review the calendar in light of your role.");
      schedules.push({...name,trigger:"calendar",minutes:0,calendar,prompt:instruction});
    } else if (source.kind === "meeting") {
      const automatic=options.electrobunRunTask===true;
      if (options.meetingStarted) schedules.push({...name,trigger:automatic ? "started" : "meetingStarted", minutes:0, prompt});
      if (options.meetingEnded) {
        const trigger=automatic ? "finished" : options.waitForTranscript ? "meetingAfterTranscript" : "meetingEnded";
        schedules.push({...name,trigger,minutes:0,prompt});
      }
    } else {
      retained.push(source);
      inactive.push(source.name);
    }
  }
  for (const timer of definition.automation.schedules) {
    const parsed = parseTimer(timer.schedule);
    if (!parsed) throw new Error("パッケージの実行時刻または間隔を確認してください。");
    if (parsed.trigger === "monday" && /^weekly-review(?:-\d+)?$/.test(timer.id)) parsed.trigger = "weeklyReview";
    if (parsed.trigger === "weekday" && /^rolling-review-\d+$/.test(timer.id)) parsed.trigger = "rollingReview";
    const name = timer.name[language] ?? timer.name.en;
    schedules.push({...parsed,...(name === timer.schedule ? {} : {name}), prompt:timer.prompt[language] ?? timer.prompt.en});
  }
  for (const schedule of schedules) validateScheduleName(schedule.name);
  return {schedules, inactive, retained};
}

export function portableSchedules(items: ScheduleDraft[], retained: Source[]) {
  const sources = retained.slice();
  const schedules: Timer[] = [];
  let nextSource = 0;
  for (const {name, trigger, minutes, prompt,calendar,cron} of items) {
    if (isMeetingSignal(trigger) || trigger === "started" || trigger === "finished" || trigger === "preparation" || trigger === "calendar") {
      const rule=trigger === "calendar" ? calendarRule(calendar) : undefined;
      const isCalendar = trigger === "preparation" || !!rule;
      while (sources.some(source => source.id === `source-${nextSource}`)) nextSource++;
      const options = rule ? {eventAt:rule.eventAt,conditions:rule.conditions,weeklyAt:rule.weeklyAt,weekday:rule.weekday,acceptedOnly:rule.acceptedOnly}
        : isCalendar ? {includeSeriesSummaries:true}
        : {meetingStarted:trigger === "started" || trigger === "meetingStarted",
          meetingEnded:trigger === "finished" || trigger === "meetingEnded" || trigger === "meetingAfterTranscript",
          waitForTranscript:trigger === "meetingAfterTranscript",...!isMeetingSignal(trigger) && {electrobunRunTask:true}};
      sources.push({id:`source-${nextSource++}`, name:name || (isCalendar ? "Calendar" : "Meeting"), kind:isCalendar ? "calendar" : "meeting",
        intervalMinutes:15, instructions:prompt, service:"", dailyAt:rule?.dailyAt,leadHours:trigger === "preparation" ? 24 : rule?.leadHours, options});
      continue;
    }
    if (Array.from(prompt).length > 500) throw new Error("書き出す予定の指示は500文字以内にしてください。");
    const time = [Math.floor(minutes/60),minutes%60].map(value => String(value).padStart(2,"0")).join(":");
    const day = trigger === "weekday" || trigger === "rollingReview" ? "weekdays" : trigger === "weeklyReview" ? "monday" : trigger;
    const schedule = trigger==="cron" ? cron! : trigger === "interval" ? `every ${minutes}m` : `${day} at ${time}`;
    const prefix = trigger === "weeklyReview" ? "weekly-review" : trigger === "rollingReview" ? "rolling-review" : "schedule";
    const id = `${prefix}-${schedules.length}`;
    schedules.push({id, name:{en:name || schedule}, schedule, prompt:{en:prompt}});
  }
  return {sources, schedules};
}
