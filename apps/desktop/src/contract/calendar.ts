export type InvitationResponse = "accepted" | "declined" | "tentative";
import type { Request } from "./request";
import type { CalendarAttendee, participantFields } from "./calendar-attendees";
import type { JoinPlan } from "./recording-preferences";
import { defaultSelection, type CalendarChoice, type CalendarProvider, type CalendarScope } from "./calendar-selection";

export type Occurrence = {event: string; start: number};
export type RecordingReservation = Occurrence & {provider: CalendarProvider};
export type ConferenceTarget = Occurrence & {host: string};

export function sameOccurrence(item: Occurrence, other: Occurrence) {
  return item.event === other.event && item.start === other.start;
}

export function canJoinAndRecord<Item extends {host?:string; allDay?:boolean}>(item?:Item): item is Item & {host:string} {
  return !!item?.host && !item.allDay;
}

export type CalendarGap = {start:number; end:number};
export type CalendarRange = {from:number; to:number};
export type PreparationSlot = Occurrence & {series: string};
export type PreparationEvent = PreparationSlot & {title: string; end: number};
export type EventInfo = Occurrence & {
  series: string; end: number; url: string; title: string; participants: string;
};
export type LinkedEventInfo = EventInfo & {invited?:number};
export type EventPreview = {participants: string; location: string; description: string; rooms?: string[]};
export type CalendarEntry = EventInfo & Partial<EventPreview> & {
  participantNames?:string[];
  attendees?:CalendarAttendee[];
  [participantFields]?:string[];
  provider?: CalendarProvider;
  calendarPage?: string;
  shortened?: boolean;
  allDay?: boolean;
  hasGuests?: boolean;
  response?: InvitationResponse | "unconfirmed" | "unknown";
  participation?: "organizer" | "personal" | "invitee" | "unknown";
  canRespond?: boolean;
  calendarID?: string;
  free?: boolean;
  away?: boolean;
};
export type CalendarLoad = {entries:CalendarEntry[];missing:CalendarProvider[];macCalendars?:CalendarChoice[]};
export type AgendaItem = Pick<CalendarEntry, "event" | "start" | "end" | "title" | "allDay" | "response" | "participation" | "canRespond" | "away" | "provider"> & {
  host?: string;
  hasCalendarPage?: boolean;
  autoRecord: boolean;
};

export const defaultCalendarFilter = {
  includeAllDay: false, includeSolo: true, includeOffline: true,
  includeUnconfirmed: false, includeDeclined: false, includeAway: false,
};
export type CalendarFilter = typeof defaultCalendarFilter;
export type CalendarPreferences = CalendarFilter & CalendarScope & {reminders:boolean};
export const defaultCalendar: CalendarPreferences = {
  ...defaultCalendarFilter, calendar: false, reminders: false, calendarSource: "mac", calendarSelection:defaultSelection,
};

export function validateCalendar({calendarSource}: CalendarPreferences) {
  if (!["mac", "google", "both"].includes(calendarSource)) throw new Error("カレンダーを選択してください。");
}

export type CalendarDirectoryRequests = {
  macCalendars: Request<{}, CalendarChoice[]>;
  openCalendarSource: Request<{provider:CalendarProvider}>;
};
export type CalendarRequests = {
  upcoming: Request<{refresh?: boolean}, {events:AgendaItem[];missing:CalendarProvider[];gaps?:CalendarGap[]}>;
  respondEvent: Request<Occurrence & {title:string; end:number; expected:CalendarEntry["response"]; response:InvitationResponse}>;
  eventPreview: Request<Occurrence, EventPreview>;
  linkedAttendees: Request<Occurrence & {id:string}, CalendarAttendee[]>;
  openCalendarPage: Request<Occurrence | {agent:string; task:string}>;
  joinEvent: Request<ConferenceTarget>;
  joinAndRecord: Request<ConferenceTarget & {id?: string; plan: JoinPlan}, string>;
  autoRecord: Request<Occurrence & {enabled: boolean}>;
  eventMeeting: Request<Occurrence & {id?: string}, string>;
  unlinkEvent: Request<{id: string}>;
  openEvent: Request<{id: string; target?: ConferenceTarget}>;
};
