import type { CalendarPreferences } from "./calendar";
import type { RecordingPreferences } from "./recording-preferences";

export const notificationStyles = ["systemNotification", "prominentPopup"] as const;
export type NotificationPreferences = {meetingDetection:boolean; notificationPresentation: typeof notificationStyles[number]};
export type MeetingNotificationSettings = NotificationPreferences & Pick<RecordingPreferences,"notifyCall"> & Pick<CalendarPreferences,"calendar"|"reminders">;

export function callNotificationsEnabled(settings:Pick<MeetingNotificationSettings,"meetingDetection"|"notifyCall">) {
  return settings.meetingDetection && settings.notifyCall;
}

export function calendarNotificationsEnabled(settings:Pick<MeetingNotificationSettings,"meetingDetection"|"calendar"|"reminders">) {
  return settings.meetingDetection && settings.calendar && settings.reminders;
}

export type MeetingNoticeAction = "join" | "joinAndRecord" | "record" | "open" | "dismiss";
export type MeetingNotice = {
  kind: "call" | "calendar";
  title: string;
  label: string;
  detail: string;
  precaution: string;
  actions: {action:MeetingNoticeAction; label:string}[];
  theme: "system" | "light" | "dark";
  textSize: number;
};
