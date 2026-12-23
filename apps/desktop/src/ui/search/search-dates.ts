import type { Filter } from "../../contract/library";

export const datePresets = [1, 7, 30] as const;
export const presetNames = {1: "今日", 7: "過去7日間", 30: "過去30日間"} as const;

export function localDate(time?: number) {
  if (time == null) return "";
  const date = new Date(time);
  return [String(date.getFullYear()).padStart(4, "0"), String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0")].join("-");
}

export function dayBoundary(value: string, next = false) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000")) return;
  const date = new Date(`${value}T00:00`);
  if (!Number.isFinite(date.getTime()) || localDate(date.getTime()) !== value) return;
  if (next) date.setDate(date.getDate() + 1);
  return date.getTime();
}

export function recentDays(days: typeof datePresets[number], today = new Date()) {
  const year = today.getFullYear(), month = today.getMonth(), day = today.getDate();
  return {from: new Date(year, month, day - days + 1).getTime(), until: new Date(year, month, day + 1).getTime()};
}

export function currentPreset({from, until}: Filter, today = new Date()) {
  return datePresets.find(days => {
    const range = recentDays(days, today);
    return range.from === from && range.until === until;
  });
}
