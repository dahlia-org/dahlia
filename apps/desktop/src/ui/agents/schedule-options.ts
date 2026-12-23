import { isMeetingSignal, weekdays, type ScheduleDraft, type Trigger } from "../../contract/tasks";
import { translate } from "../language";

export const triggers = {
  daily: "毎日", weekday: "平日", weeklyReview: "毎週月曜の振り返り", rollingReview: "平日のリスト更新", interval: "一定間隔",
  calendar: "カレンダーの通知", preparation: "会議の24時間前", started: "録音開始時", finished: "録音終了時",
  meetingStarted: "録音開始時（合図のみ）", meetingEnded:"録音終了時（合図のみ）",
  meetingAfterTranscript:"文字起こし後（合図のみ）",
  monday: "毎週月曜日", tuesday: "毎週火曜日", wednesday: "毎週水曜日", thursday: "毎週木曜日",
  friday: "毎週金曜日", saturday: "毎週土曜日", sunday: "毎週日曜日",
} as const satisfies Record<Trigger, string>;

export function clockTime(minutes: number) {
  return [Math.floor(minutes / 60), minutes % 60].map(value => String(value).padStart(2, "0")).join(":");
}

export function usesClock(trigger: Trigger) {
  return !isMeetingSignal(trigger) && !["interval", "started", "finished", "preparation", "calendar"].includes(trigger);
}

export function scheduleLabel({name, trigger, minutes,calendar}: ScheduleDraft) {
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

export function sharingScope(trigger: Trigger) {
  if (trigger === "meetingAfterTranscript") return translate("停止後に自動で文字起こしする場合、この Agent の終了の合図はすべて完了まで最長24時間待ちます。自動で知らせるのは件数だけです。文字起こしは共有しません。");
  if (isMeetingSignal(trigger)) return translate("未対応の件数だけを自動で知らせます。会議名・日時・録音の範囲・指示は共有前に確認します。");
  switch (trigger) {
    case "calendar": return translate("予定の名前・日時と件数を自動実行のモデルに送ります。参加者・説明・過去の要約は送りません。");
    case "started": return translate("毎回、会議名と録音開始時刻をモデルに送ることを許可します。");
    case "finished": return translate("毎回、会議名、開始・終了時刻、その録音の確定した文字起こしをモデルに送ることを許可します。");
    case "preparation": return translate("予定名、日時と同じ系列の過去の要約を直近3件までモデルに送ることを許可します。");
    case "weeklyReview": return translate("過去7日間の会議名、日時と保存済みの要約を直近20件までモデルに送ることを許可します。");
    case "rollingReview": return translate("前回以降（初回は7日分）の会議ID・名前・日時・要約と work/action-items.md の本文をモデルに送り、リストを更新します。要約待ちの会議も毎回5件まで再確認します。");
  }
}
