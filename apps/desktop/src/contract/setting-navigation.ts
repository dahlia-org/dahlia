import type { DisplayLanguage } from "./appearance";

export type SettingLabel = Record<DisplayLanguage,string>;

export const settingPages = {
  general: {ja:"一般", en:"General"},
  workspace: {ja:"ワークスペース", en:"Workspace"},
  connectors: {ja:"コネクタ", en:"Connectors"},
  connections: {ja:"データ・ツール連携", en:"Data & tools"},
  runtime: {ja:"実行環境", en:"Runtime Environment"},
  vision: {ja:"画像認識", en:"Vision"},
  recording: {ja:"録音と文字起こし", en:"Recording & transcription"},
  subtitles: {ja:"ライブ字幕と翻訳", en:"Live captions & translation"},
  screenshots: {ja:"スクリーンショット", en:"Screenshots"},
  appearance: {ja:"外観", en:"Appearance"},
  search: {ja:"検索", en:"Search"},
  calendar: {ja:"カレンダー", en:"Calendar"},
  meetingLinks: {ja:"会議リンク", en:"Meeting links"},
  permissions: {ja:"権限", en:"Permissions"},
  providers: {ja:"AI アカウント", en:"AI accounts"},
  generation: {ja:"要約", en:"Summary"},
  chat: {ja:"チャット", en:"Chat"},
  profile: {ja:"プロフィール", en:"Profile"},
  skills: {ja:"スキル", en:"Skills"},
  plugins: {ja:"プラグイン", en:"Plugins"},
  mcp: {ja:"Dahlia MCP", en:"Dahlia MCP"},
  storage: {ja:"クラウドストレージ", en:"Cloud Storage"},
  backup: {ja:"バックアップ", en:"Backups"},
  diagnostics: {ja:"診断", en:"Diagnostics"},
} as const satisfies Record<string,SettingLabel>;

export type SettingsPage = keyof typeof settingPages;
export type AgentDestination = {page:"agent"; agent:string; thread?:string; focus:string};
export type SettingsDestination = {page:SettingsPage; focus?:string} | AgentDestination;
export const gatewayDestination = {page:"connectors", focus:"connectors.services"} as const satisfies SettingsDestination;
export type SettingValue = string | boolean | number;
export type SettingTiming = "now" | "generation" | "agent" | "automation" | "intake" | "recording" | "chat" | "manual-now-automatic-next-recording"
  | "next-recording-transcription-generation-or-batch";
export type SettingsReview = {
  kind:"settings";
  reason?:string;
  changes:{id:string; label:SettingLabel; agent?:string; before:SettingValue; after:SettingValue; applies:SettingTiming}[];
};
