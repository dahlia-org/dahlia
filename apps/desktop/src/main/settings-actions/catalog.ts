import { colorThemes, readingWidths } from "../../contract/appearance";
import { agentLanguages, outputLanguages } from "../../contract/agent-language";
import { defaultPreferences, type Preferences } from "../../contract/preferences";
import { meetingLinkFields, meetingLinkOptions, type MeetingApplication } from "../../contract/meeting-links";
import type { Model } from "../../contract/provider";
import { visibleModels } from "../../contract/model-visibility";
import type { SettingValue } from "../../contract/setting-navigation";
import type { AgentPreference } from "../../storage/preferences";
import { protectedSettings } from "./protected-settings";
import { modelSettings } from "./models";
import { agentModelSettings } from "./agent-models";
import { agentPermissions } from "./agent-permissions";
import type { Setting } from "./setting";

const binary = [true,false];
const widths = Object.keys(readingWidths);
const styles = {concise:"brief",standard:"standard",detailed:"detailed",eventSummary:"eventSummary",eventTimeline:"eventTimeline"} as const;

function codeFor(names:Record<string,string>, value:string) {
  return Object.keys(names).find(code=>names[code]===value) ?? "custom";
}

function languageSetting(agent:AgentPreference | undefined, language:string):Setting {
  const options:Record<string,string> = agent ? agentLanguages : outputLanguages;
  const value = codeFor(options, language);
  return {
    id:agent ? "agent.language" : "workspace.outputLanguage", page:agent ? "agent" : "workspace", agent,
    label:agent ? {ja:"応答言語",en:"Agent response language"} : {ja:"回答言語",en:"Response and summary language"},
    scope:agent ? undefined : "workspace", applies:agent ? "agent" : "generation",
    value, defaultValue:agent ? "" : codeFor(outputLanguages,defaultPreferences.language), options:Object.keys(options),
    terms:Object.values(options).join(" ") + (agent ? " 自動 言語" : " 要約 言語"),
    reason:value==="custom" ? "Edit this custom language in the app to preserve its original text." : undefined,
    patch:next=>({language:options[String(next)]!}),
  };
}

function meetingLinkSettings(settings:Preferences, applications:MeetingApplication[]):Setting[] {
  return meetingLinkFields.map(field=>({
    id:`meetingLinks.${field.service}`,page:"meetingLinks",applies:"now",
    label:field.name ? {ja:`${field.name} のリンクを開くアプリ`,en:`Open ${field.name} links with`}
      : {ja:"会議リンクの共通ブラウザ",en:"Default browser for meeting links"},
    terms:`${field.domain} 参加 ブラウザ browser application`,
    value:settings[field.key],defaultValue:defaultPreferences[field.key],options:meetingLinkOptions(field,applications),
    patch:next=>({[field.key]:next}),
  }));
}

export function settingsCatalog(settings:Preferences, catalog:Model[], agent?:AgentPreference, applications:MeetingApplication[]=[]):Setting[] {
  const models = visibleModels(catalog,settings.modelVisibility);
  const themeTerms = `テーマ 色 アクセント ピンク 緑 青 オレンジ 紫 theme accent pink green blue orange purple ${Object.values(colorThemes).join(" ")}`;
  function editable<Key extends "appLanguage" | "theme" | "lightColorTheme" | "darkColorTheme" | "textSize" | "mainWidth" | "chatWidth" |
    "menuBarEvents" | "menuBarTitle" | "menuBarCountdown" | "includeSolo" | "includeOffline" |
    "includeAllDay" | "includeUnconfirmed" | "includeDeclined" | "includeAway">(
    id:string,key:Key,ja:string,en:string,options:readonly SettingValue[]=binary,terms?:string,
  ):Setting {
    return {id,page:id==="appearance.language" ? "general" : id.startsWith("calendar.") ? "calendar" : "appearance",label:{ja,en},options,terms,
      applies:"now",value:settings[key],defaultValue:defaultPreferences[key],patch:next=>({[key]:next})};
  }
  return [
    editable("appearance.theme","theme","配色","Color scheme",["system","light","dark"],"テーマ ダークモード ライトモード theme dark mode light mode"),
    editable("appearance.lightColorTheme","lightColorTheme","ライトのカラーテーマ","Light color theme",Object.keys(colorThemes),themeTerms),
    editable("appearance.darkColorTheme","darkColorTheme","ダークのカラーテーマ","Dark color theme",Object.keys(colorThemes),themeTerms),
    editable("appearance.language","appLanguage","表示言語","Display language",["system","ja","en"],"日本語 英語 Japanese English"),
    editable("appearance.textSize","textSize","文字サイズ","Text size",[12,13,14,15,16,17,18],"フォント font"),
    editable("appearance.mainWidth","mainWidth","会議とページの幅","Meeting and page width",widths),
    editable("appearance.chatWidth","chatWidth","チャットの幅","Chat width",widths),
    editable("appearance.menuBar.todayEvents","menuBarEvents","今日の予定をメニューに表示","Show today's events in the menu bar"),
    editable("appearance.menuBar.eventTitle","menuBarTitle","メニューバーに予定名を表示","Show event titles in the menu bar"),
    editable("appearance.menuBar.countdown","menuBarCountdown","開始・終了までの残り時間を表示","Show the menu bar countdown"),
    editable("calendar.allDay","includeAllDay","終日の予定","All-day events"),
    editable("calendar.withoutOtherAttendees","includeSolo","ほかの参加者がいない予定","Events without other attendees"),
    editable("calendar.withoutMeetingURL","includeOffline","通話リンクのない予定","Events without a meeting link"),
    editable("calendar.unconfirmed","includeUnconfirmed","未回答・仮承諾","Unconfirmed invitations"),
    editable("calendar.declined","includeDeclined","辞退した予定","Declined invitations"),
    editable("calendar.outOfOffice","includeAway","不在の予定","Out of office"),
    ...meetingLinkSettings(settings,applications),
    {id:"summary.style",page:"generation",label:{ja:"要約スタイル",en:"Summary style"},applies:"generation",
      value:codeFor(styles,settings.detail),defaultValue:codeFor(styles,defaultPreferences.detail),options:Object.keys(styles),
      terms:"簡潔 詳細 講演 イベント時系列",patch:value=>({detail:styles[value as keyof typeof styles]})},
    ...modelSettings(settings,models),
    languageSetting(undefined,settings.language),
    ...agent ? [languageSetting(agent,agent.language),...agentModelSettings(agent,models),...agentPermissions(agent)] : [],
    ...protectedSettings(settings),
  ];
}
