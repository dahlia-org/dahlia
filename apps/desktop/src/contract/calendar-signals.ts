import type { CalendarEntry, PreparationSlot } from "./calendar";
import type { CalendarProvider } from "./calendar-selection";

export type CalendarRule = {
  dailyAt?:string; weeklyAt?:string; weekday?:number; leadHours?:number; acceptedOnly:boolean;
};
export type SignalOccurrence = Pick<CalendarEntry,"event"|"start"|"end"|"series"|"title"|"provider"|"response"|"allDay"|"calendarPage">;
export type SignalSnapshot = {entries:SignalOccurrence[]; missing:CalendarProvider[]; preparations:PreparationSlot[]};
export type PendingOccurrence = PreparationSlot & {rule?:CalendarRule; provider?:CalendarProvider};

export function calendarRule(input:CalendarRule | undefined):CalendarRule {
  const clock = (value:unknown) => typeof value === "string" && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(value);
  if (!input || typeof input.acceptedOnly !== "boolean" ||
      (input.dailyAt !== undefined && !clock(input.dailyAt)) || (input.weeklyAt !== undefined && !clock(input.weeklyAt)) ||
      (input.weeklyAt === undefined ? input.weekday !== undefined : !Number.isInteger(input.weekday) || input.weekday! < 1 || input.weekday! > 7) ||
      (input.leadHours !== undefined && (!Number.isFinite(input.leadHours) || input.leadHours <= 0 || input.leadHours >= 168)) ||
      !(input.dailyAt || input.weeklyAt || input.leadHours)) throw new Error("カレンダーの通知条件を確認してください。");
  const {dailyAt,weeklyAt,weekday,leadHours,acceptedOnly}=input;
  return {dailyAt,weeklyAt,weekday,leadHours,acceptedOnly};
}

export function attends(entry:SignalOccurrence,rule:CalendarRule) {
  return entry.response !== "declined" && (!rule.acceptedOnly || entry.response === "accepted");
}

export function beforeMeeting(entry:SignalOccurrence,rule:CalendarRule,now:number) {
  return !!rule.leadHours && !entry.allDay && entry.start > now && entry.start <= now + rule.leadHours * 3600000 && attends(entry,rule);
}
