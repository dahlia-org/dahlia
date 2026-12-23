import type { Schedule } from "../contract/tasks";
import { calendarRule } from "../contract/calendar-signals";

export type ScheduleRow = Omit<Schedule,"enabled"|"calendar"> & {enabled:number;calendarRule:string|null};

export function readSchedule({calendarRule:raw,enabled,...row}:ScheduleRow):Schedule {
  const timing = row.trigger === "calendar" ? {calendar:calendarRule(JSON.parse(raw ?? "null"))} : {};
  return {...row,enabled:!!enabled,...timing};
}
