export type CalendarProvider = "mac" | "google";
export type CalendarSource = CalendarProvider | "both";
export type CalendarSelection = {mac:string[] | null;google:string[]};
export type CalendarScope = {calendar:boolean;calendarSource:CalendarSource;calendarSelection:CalendarSelection};
export type CalendarChoice = {id:string;title:string;account?:string;writable?:boolean;primary?:boolean};

export const calendarLimits = {mac:128,google:20};
export const defaultSelection:CalendarSelection = {mac:null,google:["primary"]};

export function includesCalendar(source:CalendarSource,provider:CalendarProvider) {
  return source==="both" || source===provider;
}

function checkedIDs(provider:CalendarProvider,ids:unknown) {
  if (!Array.isArray(ids) || !ids.length || ids.length>calendarLimits[provider] || new Set(ids).size!==ids.length ||
      ids.some(id=>typeof id!=="string" || !id.trim() || id.length>1024 || /[\u0000-\u001f]/.test(id) || id==="." || id==="..")) {
    throw new Error("カレンダーを選択してください。");
  }
  return [...ids].sort() as string[];
}

export function checkedSelection(value:CalendarSelection):CalendarSelection {
  return {mac:value?.mac===null ? null : checkedIDs("mac",value?.mac),google:checkedIDs("google",value?.google)};
}

export function sameCalendarScope(left:CalendarScope,right:CalendarScope) {
  if (left.calendar!==right.calendar || left.calendarSource!==right.calendarSource) return false;
  return (["mac","google"] as const).every(provider=>!includesCalendar(left.calendarSource,provider) ||
    JSON.stringify(left.calendarSelection[provider])===JSON.stringify(right.calendarSelection[provider]));
}

export function withoutGoogle({calendar,calendarSource,calendarSelection}:CalendarScope):CalendarScope {
  return {calendar:calendar && calendarSource!=="google",calendarSource:calendarSource==="both" ? "mac" : calendarSource,
    calendarSelection:{...calendarSelection,google:["primary"]}};
}
