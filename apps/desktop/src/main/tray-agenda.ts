import type { AgendaItem, Occurrence } from "../contract/calendar";
import type { DisplayLanguage } from "../contract/appearance";
import type { MenuBarPreferences } from "../contract/appearance";

type TrayEvent = Omit<AgendaItem, "autoRecord">;
export type TrayAgenda = {title: string; items: (Occurrence & {label:string; host?:string; allDay?:boolean})[]};

function countdown(item: TrayEvent, now: number, language: DisplayLanguage) {
  const ongoing = item.start <= now;
  const remaining = (ongoing ? item.end : item.start) - now;
  if (remaining < 60_000) {
    if (language === "en") return ongoing ? "Ends soon" : "Starts soon";
    return ongoing ? "まもなく終了" : "まもなく開始";
  }
  const minutes = Math.ceil(remaining / 60_000);
  const hours = Math.floor(minutes / 60);
  if (language === "en") {
    const parts = [hours && `${hours}h`, minutes % 60 && `${minutes % 60}m`].filter(Boolean);
    return `${ongoing ? "Ends" : "Starts"} in ${parts.join(" ")}`;
  }
  const duration = (hours ? `${hours}時間` : "") + (minutes % 60 ? `${minutes % 60}分` : "");
  return `${ongoing ? "終了" : "開始"}まで${duration}`;
}

function shortTitle(title: string, limit: number, language: DisplayLanguage) {
  const text = title.replace(/\s+/g, " ").trim() || (language === "en" ? "Event" : "予定");
  const segments = new Intl.Segmenter().segment(text);
  let length = 0;
  for (const part of segments) if (length++ === limit) return text.slice(0, part.index) + "…";
  return text;
}

export function todayAgenda(events: TrayEvent[], settings: MenuBarPreferences, now = Date.now(), language: DisplayLanguage = "ja"): TrayAgenda {
  const tomorrow = new Date(now).setHours(24, 0, 0, 0);
  const today = events.filter(item => item.end > now && item.start < tomorrow)
    .sort((left, right) => left.start - right.start || left.end - right.end || left.title.localeCompare(right.title));
  const timed = today.filter(item => !item.allDay);
  const featured = timed.reduce((current, item) => item.start <= now && item.start > current.start ? item : current, timed[0]);
  const parts: string[] = [];
  if (featured && settings.menuBarTitle) parts.push(shortTitle(featured.title, 24, language));
  if (featured && settings.menuBarCountdown) parts.push(countdown(featured, now, language));
  const time = new Intl.DateTimeFormat(language, {timeStyle:"short"});
  const ongoing = language === "en" ? " · In progress" : "　進行中";
  return {
    title: parts.join(" · ") || "Dahlia",
    items: today.map(({event, start, title, allDay, host}) => ({event, start, ...(host && {host}), ...(allDay && {allDay}),
      label:`${allDay ? (language === "en" ? "All day" : "終日") : time.format(start)}　${shortTitle(title, 48, language)}${!allDay && start <= now ? ongoing : ""}`})),
  };
}
