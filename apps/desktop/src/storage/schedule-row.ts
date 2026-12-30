import type { Schedule, ScheduleInput } from "../contract/tasks";
import { calendarRule } from "../contract/calendar-signals";

export type ScheduleRow = Omit<Schedule,"enabled"|"calendar"|"cron"> & {enabled:number;calendarRule:string|null;automation:string|null};

function options({needsModel,cron}:Pick<Schedule,"cron"|"needsModel">) {
  return {...cron && {cron},...needsModel===true && {needsModel:true}};
}

export function automation(input:ScheduleInput) {
  return input.cron || input.needsModel ? JSON.stringify(options(input)) : null;
}

export function readAutomation(raw:string|null) {
  return raw===null ? {} : options(JSON.parse(raw));
}

export function readSchedule({calendarRule:raw,enabled,automation,...row}:ScheduleRow):Schedule {
  const timing = row.trigger === "calendar" ? {calendar:calendarRule(JSON.parse(raw ?? "null"))} : {};
  return {...row,enabled:!!enabled,...timing,...readAutomation(automation)};
}
