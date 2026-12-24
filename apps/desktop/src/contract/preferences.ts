import { checkedModelVisibility, type ModelOption, type ModelVisibility } from "./model-visibility";
import type { ModelChoice } from "./provider";
import type { Request } from "./request";
import type { McpAccess, McpClient } from "./mcp-registration";
import type { BackupLocation } from "./backups";
import { volumeHost } from "./volume";
import { appearanceOf, defaultAppearance, defaultMenuBar, type Appearance, type MenuBarPreferences } from "./appearance";
import { defaultCalendar, validateCalendar, type CalendarPreferences } from "./calendar";
import { checkedSelection } from "./calendar-selection";
import { defaultMeetingLinks, validateMeetingLinks, type MeetingLinkPreferences, type MeetingApplication } from "./meeting-links";
import { notificationStyles, type NotificationPreferences } from "./meeting-notification";
import { checkedWeights, defaultSearch, type SearchPreferences } from "./search";
import { defaultAI, validateAI, type AIPreferences } from "./ai-preferences";
import { defaultRecording, validateRecording, type RecordingPreferences } from "./recording-preferences";
import { checkedRecognition, type SpeechCatalog } from "./recognition";

export type McpConfigRequest = {
  mcpConfig: Request<{client:McpClient; write:boolean; copy?:boolean}, {registration:string; error?:string}>;
};

export type ProviderPreference = "enableCodex" | "enableClaude" | "enablePi" | "modelVisibility";

export type PreferenceRequests = {
  setChatDefault: Request<{choice:ModelChoice|null; previous?:ModelChoice}>;
  setProviderPreference: Request<{key:ProviderPreference; value:boolean|ModelVisibility; previous:boolean|ModelVisibility},boolean|ModelVisibility>;
  speechCatalog: Request<{}, SpeechCatalog & {verified:boolean; choices:string[]}>;
  meetingApplications: Request<{}, MeetingApplication[]>;
  settings: Request<{}, {preferences: Preferences; installed: boolean; managedInstalled:boolean; managed:boolean; version: string}>;
  switchProfile: Request<{source:"file"|"managed"; draft:string},Pick<Preferences,"profile"|"profilePath">|null>;
  configure: Request<{preferences: Preferences; baseline?:Preferences; key?: string}>;
  uninstallPi: Request<{revision:string}>;
  models: Request<{refresh?:boolean;piOnly?:boolean}, ModelOption[]>;
};

export type Preferences = Appearance & MenuBarPreferences & CalendarPreferences & MeetingLinkPreferences & RecordingPreferences &
  AIPreferences & SearchPreferences & NotificationPreferences & {enableCodex:boolean; enableClaude:boolean; enablePi:boolean; mcp: McpAccess; backupLocation: BackupLocation; modelVisibility:ModelVisibility};

export const defaultPreferences: Preferences = {
  ...defaultAppearance, ...defaultMenuBar, ...defaultCalendar, ...defaultMeetingLinks, ...defaultRecording, ...defaultAI, ...defaultSearch,
  enableCodex:false, enableClaude:false, enablePi:true, mcp: "off", backupLocation: "mac", meetingDetection:true, notificationPresentation: "systemNotification", modelVisibility:{},
};

export function validatePreferences(input: Preferences): Preferences {
  const entries = (Object.keys(defaultPreferences) as (keyof Preferences)[]).map(key => {
    if (key === "recognition") return [key, checkedRecognition(input[key])];
    if (key === "searchWeights") return [key, checkedWeights(input[key])];
    if (key === "calendarSelection") return [key, checkedSelection(input[key])];
    if (key === "modelVisibility") return [key, checkedModelVisibility(input[key])];
    if (typeof input[key] !== typeof defaultPreferences[key]) throw new Error("設定値を確認してください。");
    return [key, input[key]];
  });
  const settings = Object.fromEntries(entries) as Preferences;
  appearanceOf(settings);
  validateCalendar(settings);
  validateMeetingLinks(settings);
  validateRecording(settings);
  if (!notificationStyles.includes(settings.notificationPresentation)) throw new Error("会議の通知方法を選択してください。");
  validateAI(settings);
  if (!["mac", "drive"].includes(settings.backupLocation) && !volumeHost(settings.backupLocation)) throw new Error("バックアップの保存先を選択してください。");
  if (!["off", "read", "write", "organize"].includes(settings.mcp)) throw new Error("MCP のアクセス範囲を確認してください。");
  if (settings.liveCanvas && !settings.imageModel) throw new Error("ライブ Canvas の画像認識モデルを選択してください。");
  return settings;
}
