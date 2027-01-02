import { language, translate } from "./language-core";
import { localDate } from "./search/search-dates";

export const phases = { starting: "録音準備中", recording: "録音中", stopping: "保存中", transcribing: "文字起こし中" } as const;
export const date = (ms: number) => new Date(ms).toLocaleString(language(), { dateStyle: "medium", timeStyle: "short" });
export const clock = (ms: number) => new Date(ms).toLocaleTimeString(language(), {timeStyle:"short"});

export function replyTime(timestamp:number, now:number) {
  const day=localDate(timestamp);
  return day===localDate(now) ? clock(timestamp) : day;
}

const relative = new Map<string, Intl.RelativeTimeFormat>();

export function relativeTime(timestamp: number, now: number) {
  const minutes = Math.floor((now - timestamp) / 60_000);
  if (minutes < 1) return translate("たった今");
  const locale = language();
  if (minutes >= 1440) return new Date(timestamp).toLocaleDateString(locale, {month:"numeric",day:"numeric"});
  let formatter = relative.get(locale);
  if (!formatter) {
    formatter = new Intl.RelativeTimeFormat(locale, {style:"narrow"});
    relative.set(locale, formatter);
  }
  return minutes < 60 ? formatter.format(-minutes, "minute") : formatter.format(-Math.floor(minutes / 60), "hour");
}

export function elapsed(ms: number, format: "compact" | "full" = "compact") {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  const parts = [Math.floor(seconds / 60) % 60, seconds % 60];
  if (format === "full" || seconds >= 3600) parts.unshift(Math.floor(seconds / 3600));
  return parts.map(n => String(n).padStart(2, "0")).join(":");
}

export function groupKey(ms: number, today: Date) {
  const day = new Date(ms);
  const midnight = new Date(today.getFullYear(), today.getMonth(), today.getDate());
  if (day >= midnight) return "今日" as const;
  midnight.setDate(midnight.getDate() - 1);
  if (day >= midnight) return "昨日" as const;
  midnight.setDate(midnight.getDate() - 5);
  if (day >= midnight) return "過去7日間" as const;
  return new Date(day.getFullYear(),day.getMonth(),1).getTime();
}

export type GroupKey = ReturnType<typeof groupKey>;

export function groupLabel(key: GroupKey) {
  return typeof key === "number" ? new Date(key).toLocaleDateString(language(), {year:"numeric",month:"long"}) : translate(key);
}
