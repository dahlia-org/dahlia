import type { CalendarProvider, CalendarSource } from "../../contract/calendar-selection";
import { translate } from "../language-core";

const labels = {mac:"Mac のカレンダー",google:"Google カレンダー",both:"Mac と Google の両方"} as const;

export function calendarName(source:CalendarSource) {
  return translate(labels[source]);
}

export function incompleteCalendar(missing:CalendarProvider[]) {
  const names = missing.length===2 ? calendarName("both") : calendarName(missing[0]!);
  return translate("{0}の一部を読み込めませんでした。空き時間は確定できません。",names);
}
