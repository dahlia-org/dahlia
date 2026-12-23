import type { AgendaItem } from "../../contract/calendar";
import { language, translate } from "../language";
import { clock } from "../time";

function day(value: number) {
  const today = new Date();
  const event = new Date(value);
  if (today.toDateString() === event.toDateString()) return translate("今日");
  today.setDate(today.getDate() + 1);
  if (today.toDateString() === event.toDateString()) return translate("明日");
  return event.toLocaleDateString(language(), {month:"short", day:"numeric", weekday:"short"});
}

export function eventTime({start, end, allDay}: AgendaItem) {
  const first = day(start);
  const last = day(allDay ? end - 1 : end);
  if (allDay) return `${first === last ? first : `${first} – ${last}`} · ${translate("終日")}`;
  return `${first} ${clock(start)} – ${first === last ? "" : last + " "}${clock(end)}`;
}

export function eventDuration({start, end}: Pick<AgendaItem,"start" | "end">) {
  const minutes = Math.max(1, Math.floor((end-start)/60_000));
  const hours = Math.floor(minutes/60);
  return [hours && translate("{0}時間", hours), minutes%60 && translate("{0}分", minutes%60)].filter(Boolean).join(" ");
}

export function eventStatus(item: AgendaItem) {
  if (item.response === "declined") return translate("辞退");
  if (item.away) return translate("不在");
  if (item.response === "tentative") return translate("仮承諾");
  if (item.response === "unconfirmed" || item.response === "unknown") return translate("未確定");
  if (!item.allDay && item.start <= Date.now()) return translate("進行中");
  return "";
}
