import { participantFields } from "./calendar-attendees";
import type { CalendarEntry, PreparationSlot } from "./calendar";
import type { CalendarProvider } from "./calendar-selection";
import { checkedConditions, type TriggerCondition } from "./trigger-conditions";

export const calendarFields=["title","participant"] as const;
export type CalendarCondition=TriggerCondition<typeof calendarFields[number]>;
export const calendarEvents=["start","before","end","invitation"] as const;
export type CalendarEvent=typeof calendarEvents[number];
export const calendarLookback=24*3600000;

export type CalendarRule = {
  eventAt?:CalendarEvent; conditions?:CalendarCondition[];
  dailyAt?:string; weeklyAt?:string; weekday?:number; leadHours?:number; acceptedOnly:boolean;
};
export type SignalOccurrence = Pick<CalendarEntry,"event"|"start"|"end"|"series"|"title"|"participantNames"|typeof participantFields|"attendees"|"provider"|"response"|"participation"|"away"|"allDay"|"calendarPage"> & Partial<Pick<CalendarEntry,"participants">>;
export type SignalSnapshot = {observedAt?:number; until?:number; entries:SignalOccurrence[]; missing:CalendarProvider[]; preparations:PreparationSlot[]};
export type PendingOccurrence = PreparationSlot & {since?:number;expires?:number;rule?:CalendarRule; provider?:CalendarProvider};

export function validEventLead(eventAt:CalendarEvent,hours?:number) {
  if (eventAt!=="before") return hours===undefined;
  return typeof hours==="number" && hours>0 && hours<168 && Math.round(hours*60)/60===hours;
}

export function calendarConditions(input:unknown) {
  return checkedConditions(calendarFields,input,()=>{throw new Error("カレンダーの通知条件を確認してください。");});
}

export function calendarRule(input:CalendarRule | undefined):CalendarRule {
  if (input?.eventAt!==undefined) {
    const {eventAt,acceptedOnly,leadHours}=input;
    if (!calendarEvents.includes(eventAt) || typeof acceptedOnly!=="boolean" || (eventAt==="invitation" && acceptedOnly) ||
        input.dailyAt!==undefined || input.weeklyAt!==undefined || input.weekday!==undefined || !validEventLead(eventAt,leadHours))
      throw new Error("カレンダーの通知条件を確認してください。");
    const conditions=calendarConditions(input.conditions);
    return {eventAt,acceptedOnly,...(eventAt==="before" && {leadHours}),...(conditions && {conditions})};
  }
  const clock = (value:unknown) => typeof value === "string" && /^(?:[01]\d|2[0-3]):[0-5]\d$/.test(value);
  if (!input || input.conditions!==undefined || typeof input.acceptedOnly !== "boolean" ||
      (input.dailyAt !== undefined && !clock(input.dailyAt)) || (input.weeklyAt !== undefined && !clock(input.weeklyAt)) ||
      (input.weeklyAt === undefined ? input.weekday !== undefined : !Number.isInteger(input.weekday) || input.weekday! < 1 || input.weekday! > 7) ||
      (input.leadHours !== undefined && (!Number.isFinite(input.leadHours) || input.leadHours <= 0 || input.leadHours >= 168)) ||
      !(input.dailyAt || input.weeklyAt || input.leadHours)) throw new Error("カレンダーの通知条件を確認してください。");
  const {dailyAt,weeklyAt,weekday,leadHours,acceptedOnly}=input;
  return {dailyAt,weeklyAt,weekday,leadHours,acceptedOnly};
}

function normalized(text:string) {
  return text.normalize("NFKC").trim().toLowerCase();
}

function matchesConditions(entry:SignalOccurrence,conditions:CalendarCondition[]) {
  let participants:string[] | undefined;
  return conditions.every(({field,operator,value})=>{
    const query=normalized(value);
    const candidates=field==="title" ? [normalized(entry.title)] : participants ??= (entry[participantFields] ?? [
      ...entry.participantNames ?? entry.participants?.split("、") ?? [],
      ...(entry.attendees ?? []).flatMap(person=>person.displayName ? [person.email,person.displayName] : [person.email]),
    ]).map(normalized);
    if (operator==="excludes") return candidates.every(text=>!text.includes(query));
    return candidates.some(text=>operator==="equals" ? text===query : operator==="startsWith" ? text.startsWith(query) : text.includes(query));
  });
}

export function attends(entry:SignalOccurrence,rule:CalendarRule) {
  return entry.response !== "declined" && (!rule.acceptedOnly || entry.response === "accepted") &&
    (!rule.conditions || matchesConditions(entry,rule.conditions));
}

export function waitingForEnd(entry:SignalOccurrence,rule:CalendarRule,now:number) {
  return rule.eventAt==="end" && entry.end>now && !entry.allDay && !entry.away && attends(entry,rule);
}

function calendarEventTime(entry:SignalOccurrence,rule:CalendarRule) {
  if (rule.eventAt==="before") return entry.start-Math.round(rule.leadHours! * 60)*60000;
  return rule.eventAt==="end" ? entry.end : entry.start;
}

export function matchesCalendarEvent(entry:SignalOccurrence,rule:CalendarRule,now:number,since?:number) {
  if (!rule.eventAt) return beforeMeeting(entry,rule,now);
  if (entry.allDay || entry.away || !(entry.end>entry.start)) return false;
  if (rule.eventAt==="invitation") return entry.participation==="invitee" && entry.response==="unconfirmed" && entry.start>now && attends(entry,rule);
  const at=calendarEventTime(entry,rule);
  if (since!==undefined && at<since) return false;
  if (rule.eventAt==="before") return entry.start>now && at<=now && attends(entry,rule);
  return at<=now && at>now-calendarLookback && attends(entry,rule);
}

export function beforeMeeting(entry:SignalOccurrence,rule:CalendarRule,now:number) {
  return !!rule.leadHours && !entry.allDay && entry.start > now && entry.start <= now + rule.leadHours * 3600000 && attends(entry,rule);
}
