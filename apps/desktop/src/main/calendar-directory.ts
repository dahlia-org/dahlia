import type { CalendarDirectoryRequests } from "../contract/calendar";
import { includesCalendar, type CalendarChoice, type CalendarProvider, type CalendarScope } from "../contract/calendar-selection";
import type { Handlers } from "../contract/request";

export function calendarDirectory(scope:()=>CalendarScope, list:()=>Promise<CalendarChoice[]>,
  open:(provider:CalendarProvider)=>Promise<boolean>): Handlers<CalendarDirectoryRequests> {
  return {
    macCalendars: () => list(),
    openCalendarSource: async ({provider}) => {
      const {calendar, calendarSource} = scope();
      if (!calendar || provider !== "mac" && provider !== "google" || !includesCalendar(calendarSource, provider)) {
        throw new Error("カレンダーを選択してください。");
      }
      try {
        if (await open(provider)) return;
      } catch {}
      throw new Error("カレンダーを開けませんでした。");
    },
  };
}
