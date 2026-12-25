import type { CalendarEntry, CalendarRange, InvitationResponse } from "./calendar";
import type { CalendarProvider, CalendarSource } from "./calendar-selection";

export type BusyInterval = {start:number;end:number};
export type CalendarListing = BusyInterval & {
  provider:CalendarProvider;
  eventID:string; calendarID:string; title:string; response:NonNullable<CalendarEntry["response"]>; allDay:boolean; shortened?:boolean;
};
export type CalendarDetail = CalendarListing & Pick<CalendarEntry,"location"|"url"|"participants"|"description">;
export type ReviewedCalendar = {calendarID:string;title:string;writable:boolean;primary:boolean};
export type CalendarReview = {kind:"calendar";source:CalendarSource;destination:string;missing:CalendarProvider[]} & (
  | {action:"list";range:CalendarRange;events:CalendarListing[];truncated:boolean;calendars:ReviewedCalendar[]}
  | {action:"get";event:CalendarDetail}
  | {action:"busy";range:CalendarRange;busy:BusyInterval[]}
);

export type CalendarFields = {title?:string;start?:number;end?:number;allDay?:boolean;location?:string;description?:string};
export type { InvitationResponse } from "./calendar";
type Existing = {current:CalendarDetail;recurring:boolean};
export type CalendarEditReview = {kind:"calendarEdit";calendarID:string;title:string;account?:string} & (
  | {action:"create";fields:CalendarFields}
  | Existing & ({action:"update";fields:CalendarFields} | {action:"delete"} | {action:"respond";response:InvitationResponse})
);
