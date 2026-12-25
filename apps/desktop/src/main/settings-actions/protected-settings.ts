import { defaultPreferences, type Preferences } from "../../contract/preferences";
import { allowsMemoryReview } from "../../contract/ai-preferences";
import { notificationStyles } from "../../contract/meeting-notification";
import { speechStallMinutes } from "../../contract/recording-preferences";
import { screenshotFormatNames, screenshotQualities } from "../../contract/screenshot-format";
import { speechLanguage } from "../../contract/recognition";
import type { SettingsPage, SettingTiming, SettingValue } from "../../contract/setting-navigation";
import type { Setting } from "./setting";

const capture = "Changes recording, transcription or live captions.";
const access = "Controls permissions, sharing or AI instructions.";
const process = "Starts or changes other work.";
const data = "Changes storage, data routing or cost.";

export function protectedSettings(settings:Preferences):Setting[] {
  function field(id:string,page:SettingsPage,ja:string,en:string,reason:string,applies:SettingTiming,
    read:(source:Preferences)=>SettingValue,options?:readonly SettingValue[]):Setting {
    const value = read(settings);
    return {id,page,label:{ja,en},reason,applies,value,defaultValue:read(defaultPreferences),
      options:options ?? (typeof value==="boolean" ? [true,false] : undefined),
      scope:id.startsWith("workspace.") ? "workspace" : undefined};
  }
  function recording(id:string,ja:string,en:string,read:(source:Preferences)=>SettingValue,options?:readonly SettingValue[],page:SettingsPage="recording") {
    return field(id,page,ja,en,capture,"recording",read,options);
  }
  const sources = ["both","mic","system"];
  return [
    {id:"general.permissions",page:"permissions",label:{ja:"アクセス権",en:"Permissions"},reason:access,applies:"now",
      terms:"マイク 画面収録 システムオーディオ カレンダー 権限 microphone screen recording system audio calendar privacy"},
    field("appearance.sidebarStyle","appearance","サイドバーの会議一覧","Sidebar list density",process,"now",prefs=>prefs.sidebarStyle,["standard","compact"]),
    field("general.audioRetention","general","音声の保存期間（日）","Recording audio retention (days)","Shortening retention can permanently delete audio.","now",prefs=>prefs.retentionDays,[0,1,3,7,14]),
    recording("meetings.source","録音元","Recording source",prefs=>prefs.source,sources),
    recording("meetings.microphone","入力機器を指定","Selected microphone",prefs=>!!prefs.microphone),
    recording("meetings.echoCancellation","エコーキャンセル","Echo cancellation",prefs=>prefs.externalEcho),
    recording("appearance.languageScope","認識言語の範囲","Recognition language scope",prefs=>prefs.recognition.scope,["all","selected"]),
    recording("appearance.enabledLanguages","認識言語の候補","Enabled recognition languages",prefs=>prefs.recognition.selected.map(speechLanguage).join(", ")),
    recording("meetings.transcriptionLanguage","文字起こしの言語","Transcription language",prefs=>prefs.locale),
    recording("meetings.automaticLanguageDetection","停止後の言語自動判定","Automatic language detection",prefs=>prefs.recognition.automatic),
    recording("meetings.stallTimeout","音声解析の待機時間（分）","Speech timeout (minutes)",prefs=>prefs.stallMinutes,speechStallMinutes),
    field("meetings.meetingDetection","general","会議の開始を通知","Meeting detection",process,"now",prefs=>prefs.meetingDetection),
    field("meetings.microphoneNotifications","general","マイク使用時の通知","Microphone meeting notifications",process,"now",prefs=>prefs.notifyCall),
    field("meetings.notificationPresentation","general","会議の通知方法","Meeting notification style",access,"now",prefs=>prefs.notificationPresentation,notificationStyles),
    recording("meetings.automaticStop","通話終了時に自動停止","Stop automatically",prefs=>prefs.autoStop),
    recording("workspace.liveTranscriptDraft","ライブ初版を保存","Save live transcript draft",prefs=>prefs.liveDraft || prefs.liveCanvas),
    recording("workspace.automaticProcessing","停止後に文字起こし","Transcribe after recording",prefs=>prefs.autoTranscribe),
    recording("meetings.liveSubtitles","ライブ字幕","Live captions",prefs=>prefs.live,undefined,"subtitles"),
    recording("meetings.liveSubtitleLanguage","字幕の認識言語","Caption language",prefs=>prefs.subtitleLocale,undefined,"subtitles"),
    recording("meetings.subtitleTranslation","字幕の翻訳","Translate captions",prefs=>prefs.translateCaptions,undefined,"subtitles"),
    recording("meetings.subtitleTranslationLanguage","翻訳先","Translation language",prefs=>prefs.translateTo,undefined,"subtitles"),
    recording("meetings.subtitleSource","字幕の対象","Caption source",prefs=>prefs.subtitleSource,sources,"subtitles"),
    recording("meetings.subtitleSegments","字幕の発話数","Caption segments",prefs=>prefs.subtitleSegments,[1,2,3,4,5],"subtitles"),
    recording("meetings.screenshotInterval","自動撮影間隔（秒）","Screenshot interval (seconds)",prefs=>prefs.screenshotInterval,[0,5,10,20,30,60,120,300],"screenshots"),
    recording("meetings.screenshotWindow","会議ウィンドウの自動選択","Automatically select the meeting window",prefs=>prefs.screenshotWindow,undefined,"screenshots"),
    recording("meetings.adaptiveScreenshots","撮影間隔を自動調整","Adaptive screenshots",prefs=>prefs.screenshotAdaptive,undefined,"screenshots"),
    recording("meetings.screenshotThreshold","画像の変化量（%）","Screenshot change threshold (%)",prefs=>prefs.screenshotChange,[5,10,20,30,50],"screenshots"),
    recording("meetings.screenshotSharedRegion","共有領域で判定","Detect shared region changes",prefs=>prefs.screenshotShared,undefined,"screenshots"),
    recording("meetings.screenshotCrop","共有コンテンツを切り抜く","Crop shared content",prefs=>prefs.screenshotCrop,undefined,"screenshots"),
    field("meetings.screenshotFormat","screenshots","スクリーンショットの保存形式","Screenshot format",capture,"manual-now-automatic-next-recording",prefs=>prefs.screenshotFormat,screenshotFormatNames),
    field("meetings.screenshotQuality","screenshots","スクリーンショットの画質","Screenshot quality",capture,"manual-now-automatic-next-recording",prefs=>prefs.screenshotQuality,screenshotQualities),
    field("calendar.sources","calendar","カレンダーの取得元","Calendar source",process,"now",prefs=>prefs.calendar ? prefs.calendarSource : "off",["off","mac","google","both"]),
    {id:"calendar.selection",page:"calendar",label:{ja:"表示するカレンダー",en:"Selected calendars"},reason:access,applies:"now",
      terms:"カレンダーの選択 予定表 Apple Google calendars selection"},
    field("meetings.calendarNotifications","calendar","予定の通知","Calendar reminders",process,"now",prefs=>prefs.reminders),
    field("backups.destination","backup","バックアップの保存先","Backup destination",data,"now",
      prefs=>prefs.backupLocation.startsWith("volume:") ? "volume" : prefs.backupLocation,["mac","drive","volume"]),
    field("search.ranking","search","検索結果の優先順位をカスタマイズ","Custom search ranking",process,"now",prefs=>prefs.customRanking),
    field("meetings.liveCanvas","vision","ライブ Canvas を開始","Live Canvas",access,"recording",prefs=>prefs.liveCanvas),
    field("summary.afterTranscription","generation","文字起こし後に自動で要約する","Summarize after transcription",data,"recording",prefs=>prefs.autoSummary),
    field("summary.customInstructions","chat","要約にカスタム指示を使用","Use custom instructions in summaries",access,"generation",prefs=>prefs.applyToSummary),
    field("agents.customInstructions","chat","カスタム指示を設定済み","Custom instructions configured",access,"chat",prefs=>!!prefs.instructions),
    field("agents.profilePath","profile","プロフィールファイルを指定","Profile file selected",access,"chat",prefs=>!!prefs.profilePath),
    field("agents.deliveryMode","chat","実行中の追加送信","Chat follow-up behavior",process,"chat",prefs=>prefs.followUp,["steer","queue"]),
    field("agents.continueAfterRestart","chat","クラッシュのあとにチャットを続ける","Continue chats after a crash",data,"chat",prefs=>prefs.continueAfterRestart),
    field("agents.taskModel","chat","手動タスクのモデル","Manual task model",access,"now",prefs=>prefs.taskModel),
    field("agents.autoReviewModel","chat","AI 審査モデル","Auto review model",access,"now",prefs=>prefs.reviewModel),
    field("agents.autoReviewTriage","chat","OpenJev 事前審査","OpenJev triage",access,"now",prefs=>!!prefs.triageHost),
    field("agents.memoryReview","memory","メモリーの自動整理（Dreaming）","Organize memory automatically (Dreaming)",data,"now",allowsMemoryReview),
    field("agents.memoryEffort","memory","メモリーの自動整理の推論強度","Dreaming reasoning effort",access,"agent",prefs=>prefs.dreamThinking,["low","medium"]),
    field("agents.memoryModel","memory","メモリーの自動整理モデル","Dreaming model",access,"agent",prefs=>prefs.dreamModel),
    {...field("agents.modelVisibility","providers","モデル","Models",data,"now",prefs=>Object.keys(prefs.modelVisibility).length),
      terms:"モデルの表示設定 候補 非表示 一覧 model visibility model picker hidden models count of visibility overrides"},
    field("providers.codex","providers","Codex を使用","Use Codex",data,"now",prefs=>prefs.enableCodex),
    field("providers.pi","providers","Pi を使用","Use Pi",data,"now",prefs=>prefs.enablePi),
    field("providers.claude","providers","Claude を使用","Use Claude",data,"now",prefs=>prefs.enableClaude),
    {...field("providers.accounts","providers","プロバイダーの既定モデルを指定","Provider account default model selected",access,"chat",prefs=>!!prefs.provider),
      scope:"providerAccount",terms:"サインイン ログイン API キー 接続 sign in login api key"},
  ];
}
