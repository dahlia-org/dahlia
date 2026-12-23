import { sameOccurrence, type CalendarEntry, type CalendarLoad, type CalendarPreferences } from "../contract/calendar";
import { sameCalendarScope } from "../contract/calendar-selection";
import { calendarNotificationsEnabled, type NotificationPreferences } from "../contract/meeting-notification";
import { conferenceURL } from "../platform/conference";
import { visible } from "./calendar-visibility";

type Source = {
  settings: () => CalendarPreferences & Pick<NotificationPreferences,"meetingDetection">;
  cached: () => CalendarEntry[];
  refresh: (signal: AbortSignal) => Promise<CalendarLoad>;
};

export type CalendarReminder = ReturnType<typeof calendarReminder>;

export function calendarReminder({event, start, end, provider = "mac", title, url}: CalendarEntry, source: Source) {
  const scope = source.settings();
  const host = conferenceURL(url)?.host;
  function match(items: CalendarEntry[]) {
    const settings = source.settings();
    const now = Date.now();
    if (!calendarNotificationsEnabled(settings) || !sameCalendarScope(scope,settings) || now < start-60_000 || now >= end) return;
    return items.find(item => sameOccurrence(item,{event,start}) && (item.provider ?? "mac") === provider && !item.allDay &&
      item.end === end && item.title === title && conferenceURL(item.url)?.host === host && visible(item,settings));
  }
  const current = () => !!match(source.cached());
  return {
    kind: "calendar" as const, key:`${provider}:${event}:${start}`, start, end, title, host, current,
    async refresh(signal: AbortSignal) {
      signal.throwIfAborted();
      const {entries} = await source.refresh(signal);
      signal.throwIfAborted();
      const item = match(entries);
      if (!item || !current()) throw new Error("予定が変わりました。カレンダーを確認してください。");
      return item;
    },
  };
}
