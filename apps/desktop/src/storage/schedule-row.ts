import { normalizeRoute } from "../contract/automation";
import { normalizeDestination } from "../contract/intake";
import { routable, type Schedule, type ScheduleDraft } from "../contract/tasks";
import { calendarRule } from "../contract/calendar-signals";

export type ScheduleRow = Omit<Schedule,"enabled"|"calendar"|"route"|"destination"> & {enabled:number;calendarRule:string|null;automation:string|null};

function options({route,destination}:Pick<ScheduleDraft,"route"|"destination">) {
  return {...route!==undefined && {route:normalizeRoute(route)},...destination!==undefined && {destination:normalizeDestination(destination)}};
}

export function missingRecipient(input:ScheduleDraft) {
  return !!input.route && !input.destination;
}

export function automation(input:ScheduleDraft) {
  if (input.route===undefined && input.destination===undefined) return null;
  if (!routable(input.trigger)) throw new Error("予定の実行条件を確認してください。");
  return JSON.stringify({...options(input),...missingRecipient(input) && {needsModel:true}});
}

export function readAutomation(raw:string|null) {
  if (raw===null) return {};
  const parsed=JSON.parse(raw);
  return {...options(parsed),...parsed.needsModel===true && {needsModel:true}};
}

export function readSchedule({calendarRule:raw,enabled,automation,...row}:ScheduleRow):Schedule {
  const timing = row.trigger === "calendar" ? {calendar:calendarRule(JSON.parse(raw ?? "null"))} : {};
  return {...row,enabled:!!enabled,...timing,...readAutomation(automation)};
}
