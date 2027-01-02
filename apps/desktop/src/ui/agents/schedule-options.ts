import { isMeetingSignal, weekdays, type ScheduleDraft, type Trigger } from "../../contract/tasks";
import type { CalendarEvent, CalendarRule } from "../../contract/calendar-signals";
import { translate } from "../language-core";

export const calendarEventNames = {
  start:"予定の開始時", before:"予定の開始前", end:"予定の終了時", invitation:"未回答の招待を新たに検出した時",
} as const satisfies Record<CalendarEvent, string>;

export const triggers = {
  cron:"カスタム cron", daily: "毎日", weekday: "平日", weeklyReview: "毎週月曜の振り返り", rollingReview: "平日のリスト更新", interval: "一定間隔",
  calendar: "カレンダーの通知", preparation: "会議の24時間前", started: "録音開始時", finished: "録音停止時",
  meetingStarted: "録音開始時（合図のみ）", meetingEnded:"録音終了時（合図のみ）",
  meetingAfterTranscript:"文字起こし後（合図のみ）",
  monday: "毎週月曜日", tuesday: "毎週火曜日", wednesday: "毎週水曜日", thursday: "毎週木曜日",
  friday: "毎週金曜日", saturday: "毎週土曜日", sunday: "毎週日曜日",
} as const satisfies Record<Trigger, string>;

export function clockTime(minutes: number) {
  return [Math.floor(minutes / 60), minutes % 60].map(value => String(value).padStart(2, "0")).join(":");
}

export function usesClock(trigger: Trigger) {
  return !isMeetingSignal(trigger) && !["cron","interval", "started", "finished", "preparation", "calendar"].includes(trigger);
}

export function calendarEventLabel(eventAt:CalendarEvent,leadHours?:number) {
  if (eventAt!=="before" || !leadHours) return translate(calendarEventNames[eventAt]);
  return Number.isInteger(leadHours) ? translate("予定の開始{0}時間前",leadHours)
    : translate("予定の開始{0}分前",Math.round(leadHours*60));
}

export function scheduleLabel({name, trigger, minutes,calendar,cron}: ScheduleDraft) {
  if (trigger==="cron") return [name,cron].filter(Boolean).join(" · ");
  if (trigger === "calendar" && calendar?.eventAt) return [name,calendarEventLabel(calendar.eventAt,calendar.leadHours),
    calendar.acceptedOnly && translate("承諾した予定だけ")].filter(Boolean).join(" · ");
  if (trigger === "calendar" && calendar) {
    const {dailyAt,weeklyAt,weekday,leadHours,acceptedOnly}=calendar;
    const lead = leadHours && (Number.isInteger(leadHours*60) && leadHours<1
      ? translate("会議の{0}分前",leadHours*60) : translate("会議の{0}時間前",leadHours));
    return [name || translate(triggers.calendar),dailyAt && `${translate("毎日")} ${dailyAt}`,
      weeklyAt && weekday && `${translate(triggers[weekdays[weekday-1]!])} ${weeklyAt}`,lead,
      acceptedOnly && translate("承諾した予定だけ")].filter(Boolean).join(" · ");
  }
  const label = trigger === "interval" ? translate("{0} 分ごと", minutes) : translate(triggers[trigger]);
  return [name,label,usesClock(trigger) ? clockTime(minutes) : undefined].filter(Boolean).join(" · ");
}

export function sharingScope(trigger: Trigger,calendar?:CalendarRule) {
  if (calendar?.eventAt) return translate("予定の名前と日時を共有");
  if (trigger === "meetingAfterTranscript") return translate("停止後に自動で文字起こしする場合、この Bot の終了の合図はすべて完了まで最長24時間待ちます。自動で知らせるのは件数だけです。文字起こしは共有しません。");
  if (isMeetingSignal(trigger)) return translate("未対応の件数だけを自動で知らせます。会議名・日時・録音の範囲・指示は共有前に確認します。");
  switch (trigger) {
    case "calendar": return translate("予定の名前・日時と件数をモデルに送ります。参加者・説明・過去の要約は送りません。");
    case "started": case "finished":
      return [translate(trigger==="started" ? "会議名、録音開始時刻、会議と録音の ID をモデルに送ります。"
        : "会議名、録音の開始・停止時刻、会議と録音の ID をモデルに送ります。"),
        translate("要約と文字起こしは、必要なときだけ Bot が権限の範囲内で参照します。")].join(" ");
    case "preparation": return translate("予定名、日時と同じ系列の過去の要約を直近3件までモデルに送ることを許可します。");
    case "weeklyReview": return translate("過去7日間の会議名、日時と保存済みの要約を直近20件までモデルに送ることを許可します。");
    case "rollingReview": return translate("前回以降（初回は7日分）の会議ID・名前・日時・要約と work/action-items.md の本文をモデルに送り、リストを更新します。要約待ちの会議も毎回5件まで再確認します。");
  }
}
