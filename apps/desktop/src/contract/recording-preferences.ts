import { defaultRecognition, speechLocale, type LanguageDetection, type Recognition } from "./recognition";
import { screenshotFormats, screenshotQualities, type ImageEncoding, type ScreenshotFormat } from "./screenshot-format";

export const speechStallMinutes = [1, 2, 3];
export type TranscriptionPreferences = {locale: string; languageDetection: LanguageDetection; stallMinutes: number};
type Source = "both" | "mic" | "system";

export const defaultScreenshots = {
  screenshotChange: 5, screenshotAdaptive: true, screenshotShared: false, screenshotCrop: false, screenshotInterval: 0,
  screenshotWindow: false, screenshotFormat: "webp" as ScreenshotFormat, screenshotQuality: 80,
};
export type ScreenshotPreferences = typeof defaultScreenshots;

export function screenshotEncoding({screenshotFormat, screenshotQuality}: Pick<ScreenshotPreferences, "screenshotFormat" | "screenshotQuality">): ImageEncoding {
  return {format: screenshotFormat, quality: screenshotQuality};
}
export type RecordingPreferences = ScreenshotPreferences & {
  locale:string; stallMinutes:number; recognition:Recognition;
  source: Source; microphone: string; externalEcho: boolean; autoTranscribe: boolean; retentionDays: number;
  live: boolean; liveCanvas: boolean; subtitleLocale: string; subtitleSource: Source;
  subtitleSegments: number; translateCaptions: boolean; translateTo: string; notifyCall: boolean; autoStop: boolean;
};

export type RecordingChoices = Pick<RecordingPreferences,"source"|"microphone"|"live"|"subtitleLocale">;
type CaptureSharing = {analyzeCaptures?:boolean};
export type RecordingSetup = RecordingChoices & CaptureSharing & {locale:string; captureDisplay:boolean; liveCanvas:boolean};
export type RecordingStart = boolean | RecordingSetup;

export function recordingChoices({source,microphone,live,subtitleLocale}:RecordingChoices):RecordingChoices {
  return {source,microphone,live,subtitleLocale};
}

export function captionInputs({source,subtitleSource}:Pick<RecordingPreferences,"source"|"subtitleSource">):Source {
  return source === "both" || source === subtitleSource ? subtitleSource : "both";
}

export function validMicrophone(value:unknown):value is string {
  return typeof value === "string" && value.length <= 1024 && !value.includes("\0") && value.isWellFormed();
}

export function recordingSetup(settings:RecordingPreferences & CaptureSharing):RecordingSetup {
  const {locale,screenshotInterval,liveCanvas}=settings;
  return {...recordingChoices(settings),locale,captureDisplay:screenshotInterval>0,liveCanvas,analyzeCaptures:!!settings.analyzeCaptures};
}

export function requireRecordingSetup(settings:RecordingPreferences & CaptureSharing, expected:RecordingSetup) {
  const current=recordingSetup(settings);
  if (!expected || (Object.keys(current) as (keyof RecordingSetup)[]).some(key=>current[key]!==expected[key])) {
    throw new Error("録音設定が変わりました。内容を確認してから再度お試しください。");
  }
}

export type JoinPlan = CaptureSharing & {capture: "off" | "display" | "window"; liveCanvas: boolean};

export function joinPlan({screenshotWindow, screenshotInterval, liveCanvas,analyzeCaptures}:RecordingPreferences & CaptureSharing):JoinPlan {
  return {capture:screenshotWindow ? "window" : screenshotInterval ? "display" : "off",liveCanvas,analyzeCaptures:!!analyzeCaptures};
}

export const defaultRecording: RecordingPreferences = {
  ...defaultScreenshots,
  source: "both", microphone: "", externalEcho: false, autoTranscribe: true, retentionDays: 3,
  locale: "ja-JP", recognition: defaultRecognition, stallMinutes: 1, live: false, liveCanvas: false,
  subtitleLocale: "ja-JP", subtitleSource: "both", subtitleSegments: 4, translateCaptions: false, translateTo: "en-US",
  notifyCall: false, autoStop: false,
};

export function validateRecording(input: RecordingPreferences) {
  if (![5, 10, 20, 30, 50].includes(input.screenshotChange)) throw new Error("画像の変化量を選択してください。");
  if (![0, 5, 10, 20, 30, 60, 120, 300].includes(input.screenshotInterval)) throw new Error("撮影間隔を確認してください。");
  if (!Object.hasOwn(screenshotFormats, input.screenshotFormat) || !screenshotQualities.includes(input.screenshotQuality)) {
    throw new Error("スクリーンショットの形式と画質を選択してください。");
  }
  if (![0, 1, 3, 7, 14].includes(input.retentionDays)) throw new Error("音声の保存期間を選択してください。");
  if (!speechStallMinutes.includes(input.stallMinutes)) throw new Error("音声解析の待機時間を確認してください。");
  if (!speechLocale(input.locale)) throw new Error("認識言語を選択してください。");
  if ((input.subtitleLocale !== "" && input.subtitleLocale !== "auto" && !speechLocale(input.subtitleLocale)) || !speechLocale(input.translateTo) ||
      ![1, 2, 3, 4, 5].includes(input.subtitleSegments) || !["mic", "system", "both"].includes(input.subtitleSource)) {
    throw new Error("字幕の設定を確認してください。");
  }
  if (!["both", "mic", "system"].includes(input.source) || !validMicrophone(input.microphone)) {
    throw new Error("録音元を選択してください。");
  }
}
