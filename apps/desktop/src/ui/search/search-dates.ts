import type { Filter } from "../../contract/library";

export const datePresets = [1, 7, 30] as const;
export const presetNames = {1: "今日", 7: "過去7日間", 30: "過去30日間"} as const;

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
