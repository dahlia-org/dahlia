import type { ProjectDay } from "../../contract/library";

export function monthStart(time: number, delta = 0) {
  const date = new Date(time);
  return new Date(date.getFullYear(), date.getMonth() + delta, 1).getTime();
}

export function monthCells(month: number, activity: ProjectDay[], firstWeekday: number) {
  const start = new Date(month);
  const year = start.getFullYear(), index = start.getMonth();
  const leading = (start.getDay() - firstWeekday + 7) % 7;
  const length = new Date(year, index + 1, 0).getDate();
  const byDay = new Map(activity.map(entry => [entry.day, entry]));
  return Array.from({length: Math.ceil((leading + length) / 7) * 7}, (_, offset) => {
    const day = offset - leading + 1;
    const date = new Date(year, index, day);
    return {date, inMonth: day >= 1 && day <= length, entry: byDay.get(day)};
  });
}

export function firstWeekday(locale: string) {
  const region = new Intl.Locale(locale) as Intl.Locale & {getWeekInfo?: () => {firstDay: number}};
  return (region.getWeekInfo?.().firstDay ?? 7) % 7;
}
