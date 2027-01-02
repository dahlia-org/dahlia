import type { CalendarFilter } from "../../contract/calendar";

export const filters = {
  includeSolo:["calendar.withoutOtherAttendees","ほかの参加者がいない予定"],
  includeOffline:["calendar.withoutMeetingURL","通話リンクのない予定"],
  includeUnconfirmed:["calendar.unconfirmed","未回答・仮承諾"],
  includeDeclined:["calendar.declined","辞退した予定"],
  includeAway:["calendar.outOfOffice","不在の予定"],
  includeAllDay:["calendar.allDay","終日の予定"],
} as const satisfies Record<keyof CalendarFilter, [string,string]>;
