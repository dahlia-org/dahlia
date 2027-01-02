import type { AgendaItem, Occurrence } from "../../contract/calendar";
import { language, translate } from "../language-core";
import { clock } from "../time";

export function occurrenceKey({event,start}:Occurrence) {
  return `${event}:${start}`;
}

function day(value: number) {
  const today = new Date();
  const event = new Date(value);
  if (today.toDateString() === event.toDateString()) return translate("今日");
  today.setDate(today.getDate() + 1);
  if (today.toDateString() === event.toDateString()) return translate("明日");
  return event.toLocaleDateString(language(), {month:"short", day:"numeric", weekday:"short"});
}

export function eventTime({start, end, allDay}: AgendaItem, compact = false) {
  const first = day(start);
  const last = day(allDay ? end - 1 : end);
  if (allDay) return `${first === last ? first : `${first} – ${last}`} · ${translate("終日")}`;
  if (compact && first === last && first === translate("今日")) return `${clock(start)}–${clock(end)}`;
  return `${first} ${clock(start)} – ${first === last ? "" : last + " "}${clock(end)}`;
}

export function eventDuration({start, end}: Pick<AgendaItem,"start" | "end">) {
  const minutes = Math.max(1, Math.floor((end-start)/60_000));
  const hours = Math.floor(minutes/60);
  return [hours && translate("{0}時間", hours), minutes%60 && translate("{0}分", minutes%60)].filter(Boolean).join(" ");
}
