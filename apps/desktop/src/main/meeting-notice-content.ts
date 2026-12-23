import type { MeetingNotice } from "../contract/meeting-notification";
import type { Preferences } from "../contract/preferences";
import { joinPlan, recordingSetup, type JoinPlan } from "../contract/recording-preferences";
import type { CalendarReminder } from "./calendar-reminder";
import type { ShellLanguage } from "./shell-language";

export type MeetingSignal = CalendarReminder | {kind:"call"; key:"call"};

export function captureDescription({capture,liveCanvas,analyzeCaptures}: JoinPlan, text: ShellLanguage["text"]) {
  const target = capture === "window" ? text("会議ウィンドウのみ自動撮影") :
    capture === "display" ? text("主画面全体を自動撮影") : text("自動撮影なし");
  return [target,analyzeCaptures && text("撮影画像を AI に送信"),liveCanvas && text("ライブ Canvas に送信")].filter(Boolean).join(" · ");
}

export function meetingNotice(source:MeetingSignal, settings:Preferences, busy:boolean, {language,text}:ShellLanguage) {
  const {theme,textSize} = settings;
  const setup = recordingSetup(settings);
  const plan = joinPlan(settings);
  const event = source.kind === "calendar" ? source : undefined;
  const actions:MeetingNotice["actions"] = [];
  if (!busy) actions.push(event?.host ? {action:"joinAndRecord",label:text("参加して録音")} : {action:"record",label:text("録音を開始")});
  if (event) actions.push(event.host ? {action:"join",label:text("参加のみ")} : {action:"open",label:text("会議を開く")});
  actions.push({action:"dismiss",label:text("閉じる")});
  const audio = text(setup.source === "mic" ? "マイクのみ" : setup.source === "system" ? "Mac の音声のみ" : "マイクと Mac の音声");
  const capture = event?.host ? plan : {...plan,capture:setup.captureDisplay ? "display" as const : "off" as const};
  const time = new Intl.DateTimeFormat(language(),{hour:"numeric",minute:"2-digit"});
  const notice:MeetingNotice = {
    kind:source.kind, theme, textSize, actions,
    label:event ? text("カレンダーの予定") : "Dahlia",
    title:event ? event.title.replace(/\s+/g," ").trim().slice(0,300).toWellFormed() || text("予定") : text("通話を検知しました"),
    detail:event ? [`${time.format(event.start)} – ${time.format(event.end)}`,event.host].filter(Boolean).join("  ·  ") : text("新しい会議として録音できます。"),
    precaution:busy ? "" : `${audio} · ${captureDescription(capture,text)}`,
  };
  return {notice,setup,plan};
}
