import { translate } from "../language";
import type { ReactNode } from "react";
import { RecordingInputs } from "../RecordingInputs";
import type { RequestClient } from "../../contract/request";
import type { MicrophoneRequests } from "../../contract/media";
import { speechStallMinutes, type RecordingPreferences } from "../../contract/recording-preferences";
import { screenshotFormatNames, screenshotFormats, screenshotQualities, type ScreenshotFormat } from "../../contract/screenshot-format";
import { RecognitionLanguage, type SpeechState } from "./RecognitionLanguage";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props<Settings = RecordingPreferences> = {
  settings: Settings;
  update: (patch: Partial<Settings>) => void;
  disabled: boolean;
};

export function RecordingSettings({ api, settings, update, disabled, speech, microphoneTest }: Props & {
  api: RequestClient<MicrophoneRequests>; speech:SpeechState; microphoneTest:ReactNode;
}) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("文字起こし")}</legend>
    <small data-setting="workspace.processingLocation" tabIndex={-1}>{translate("録音と文字起こしはこの Mac で処理します。要約などの AI 機能では、選択したプロバイダーに内容を送信します。")}</small>
    <SettingsSection title={translate("入力")}>
      <RecordingInputs api={api} settings={settings} update={update}/>
      {settings.source==="both" && <SettingRow title={translate("文字起こし時に外部マイクでもエコーを抑える（内蔵は自動）")} setting="meetings.echoCancellation">
        <input type="checkbox" role="switch" checked={settings.externalEcho} onChange={event=>update({externalEcho:event.target.checked})}/>
      </SettingRow>}
    </SettingsSection>
    {microphoneTest}
    <SettingsSection title={translate("言語")}>
      <RecognitionLanguage settings={settings} update={update} speech={speech}/>
    </SettingsSection>
    <SettingsSection title={translate("自動処理")}>
      <SettingRow title={translate("録音中に確定した発話を初版として保存")} setting="workspace.liveTranscriptDraft"
        description={translate("字幕の表示や翻訳とは別に、録音元すべてを認識します。停止後の文字起こしは次の版になります。")}>
        <input type="checkbox" role="switch" checked={settings.liveDraft || settings.liveCanvas} disabled={settings.liveCanvas} onChange={event=>update({liveDraft:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("録音停止後に文字起こしする")} setting="workspace.automaticProcessing">
        <input type="checkbox" role="switch" checked={settings.autoTranscribe} onChange={event=>update({autoTranscribe:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("音声解析が進まないときの待機時間")} setting="meetings.stallTimeout"
        description={translate("処理が進んでいる間は停止しません。停止した録音はダッシュボードの「未処理の録音」から再試行できます。")}>
        <select value={settings.stallMinutes} onChange={event=>update({stallMinutes:Number(event.target.value)})}>
          {speechStallMinutes.map(minutes=><option key={minutes} value={minutes}>{minutes}{translate("分")}</option>)}
        </select>
      </SettingRow>
      <SettingRow title={translate("通話終了時に録音を自動停止")} setting="meetings.automaticStop"
        description={settings.autoStop && translate("30秒以上検知した通話が対象です。ブラウザでは会議ウィンドウの確認に画面収録権限が必要です。対面の会議は手動で停止してください。")}>
        <input type="checkbox" role="switch" checked={settings.autoStop} onChange={event=>update({autoStop:event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function ScreenshotSettings({settings, update, disabled}: Props<RecordingPreferences & {analyzeCaptures:boolean}>) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("スクリーンショット")}</legend>
    {settings.analyzeCaptures && <small>{translate("撮影画像を AI に送信")} · {translate("撮影後に画像を自動解析")}</small>}
    <SettingsSection title={translate("自動撮影")}>
      <SettingRow title={translate("次の録音から主画面全体を自動撮影")} setting="meetings.screenshotInterval"
        description={translate("オフでも録音中に主画面またはウィンドウを選んで開始できます（間隔 20 秒）。")}>
        <select value={settings.screenshotInterval} onChange={event=>update({screenshotInterval:Number(event.target.value)})}>
          <option value={0}>{translate("オフ")}</option>{[5,10,20,30,60,120,300].map(seconds=><option key={seconds} value={seconds}>{seconds} {translate("秒ごと")}</option>)}
        </select>
      </SettingRow>
      <SettingRow title={translate("「参加して録音」で会議ウィンドウを自動撮影")} setting="meetings.screenshotWindow"
        description={<>{translate("主画面の代わりに参加先のウィンドウだけを撮影します。間隔がオフなら 20 秒です。特定できないときは録音中に手動で選べます。")}
          {settings.liveCanvas && <strong>{translate("新しい画像はライブ Canvas にも送信されます。")}</strong>}</>}>
        <input type="checkbox" role="switch" name="screenshotWindow" checked={settings.screenshotWindow} onChange={event=>update({screenshotWindow:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("画面の変化が落ち着いたら間隔を待たずに撮影")} setting="meetings.adaptiveScreenshots">
        <input type="checkbox" role="switch" checked={settings.screenshotAdaptive} onChange={event=>update({screenshotAdaptive:event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={translate("共有コンテンツ")} description={translate("原画像は Mac に残ります。範囲が検出できない場合は撮影対象全体を使用します。")}>
      <SettingRow title={translate("共有コンテンツの範囲を優先して変化を判定")} setting="meetings.screenshotSharedRegion">
        <input type="checkbox" role="switch" checked={settings.screenshotShared} onChange={event=>update({screenshotShared:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("検出した共有コンテンツを自動で切り抜く")} setting="meetings.screenshotCrop">
        <input type="checkbox" role="switch" checked={settings.screenshotCrop} onChange={event=>update({screenshotCrop:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("自動撮影で保存する画面の変化量")} setting="meetings.screenshotThreshold">
        <select value={settings.screenshotChange} onChange={event=>update({screenshotChange:Number(event.target.value)})}>
          {[5,10,20,30,50].map(value=><option key={value} value={value}>{value}{translate("% 以上")}</option>)}
        </select>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={translate("保存形式")}>
    <label data-setting="meetings.screenshotFormat">{translate("保存形式")}<select value={settings.screenshotFormat}
      onChange={event=>update({screenshotFormat:event.target.value as ScreenshotFormat})}>
      {screenshotFormatNames.map(format=><option key={format} value={format}>{screenshotFormats[format].label}</option>)}
    </select></label>
    <label data-setting="meetings.screenshotQuality">{translate("画質")}<select value={settings.screenshotQuality}
      disabled={!screenshotFormats[settings.screenshotFormat].lossy} onChange={event=>update({screenshotQuality:Number(event.target.value)})}>
      {screenshotQualities.map(quality=><option key={quality} value={quality}>{quality}</option>)}
    </select></label>
    <small>{translate("手動撮影と切り抜きにはすぐ、自動撮影には次の録音から適用します。保存済みの画像は変換しません。PNG は画質を落とさず保存します。")}</small>
    </SettingsSection>
  </fieldset>;
}
