import { createMemo, Show } from "solid-js";
import type { PreferenceRequests } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import type { MicrophoneRequests } from "../../contract/media";
import { speechStallMinutes, type RecordingPreferences } from "../../contract/recording-preferences";
import { screenshotFormatNames, screenshotFormats, screenshotQualities, type ScreenshotFormat } from "../../contract/screenshot-format";
import { createMicrophones, Volume } from "../RecordingControls";
import { createTranslator } from "../language";
import { MicrophoneOptions } from "./MicrophoneOptions";
import { MicrophoneTest } from "./MicrophoneTest";
import { RecognitionLanguage } from "./RecognitionLanguage";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props<Settings = RecordingPreferences> = {
  settings: Settings;
  update: (patch: Partial<Settings>) => void;
  disabled: boolean;
};

type Inputs=Props & {api:RequestClient<MicrophoneRequests>};

function MicrophoneField(props:Inputs) {
  const t=createTranslator();
  const {devices,failed,refresh}=createMicrophones(props.api);
  const selected=()=>props.settings.microphone;
  const device=createMemo(()=>devices()?.find(item=>selected() ? item.id===selected() : item.isDefault));
  return <>
    <div class="microphone-field" data-setting="meetings.microphone">
      <label>{t("入力機器")}<select name="microphone" onChange={event=>props.update({microphone:event.currentTarget.value})}>
        <MicrophoneOptions devices={devices()} selected={selected()}/>
      </select></label>
      <Show when={device()?.builtInVolume && JSON.stringify([selected(),device()!.id])} keyed>{_key=>
        <Volume api={props.api} device={device()!} useDefault={!selected()} disabled={props.disabled} refresh={refresh}/>}
      </Show>
    </div>
    <Show when={failed()}><p role="alert">{t("入力機器一覧を取得できませんでした。")}
      <button type="button" onClick={refresh}>{t("再試行")}</button></p></Show>
  </>;
}

export function SourceOptions(props:{value:RecordingPreferences["source"]}) {
  const t=createTranslator();
  return <>
    <option value="both" selected={props.value==="both"}>{t("マイクと Mac の音声")}</option>
    <option value="mic" selected={props.value==="mic"}>{t("マイクのみ")}</option>
    <option value="system" selected={props.value==="system"}>{t("Mac の音声のみ")}</option>
  </>;
}

export function RecordingInputs(props:Inputs) {
  const t=createTranslator();
  return <>
    <label data-setting="meetings.source">{t("録音元")}<select name="source" onChange={event=>props.update({source:event.currentTarget.value as RecordingPreferences["source"]})}>
      <SourceOptions value={props.settings.source}/>
    </select></label>
    <Show when={props.settings.source!=="system"}><MicrophoneField {...props}/></Show>
    {props.settings.source==="both" && <SettingRow title={t("文字起こし時に外部マイクでもエコーを抑える（内蔵は自動）")} setting="meetings.echoCancellation">
      <input type="checkbox" role="switch" checked={props.settings.externalEcho} onChange={event=>props.update({externalEcho:event.currentTarget.checked})}/>
    </SettingRow>}
  </>;
}

export function RecordingSettings(props:Inputs & {blocked:boolean;api:Parameters<typeof MicrophoneTest>[0]["api"] & RequestClient<Pick<PreferenceRequests,"speechCatalog">>}) {
  const {update}=props;
  const t=createTranslator();
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("文字起こし")}</legend>
    <small data-setting="workspace.processingLocation" tabindex={-1}>{t("録音と文字起こしはこの Mac で処理します。要約などの AI 機能では、選択したプロバイダーに内容を送信します。")}</small>
    <SettingsSection title={t("入力")}>
      <RecordingInputs {...props}/>
    </SettingsSection>
    <MicrophoneTest api={props.api} settings={props.settings} blocked={props.blocked}/>
    <SettingsSection title={t("言語")}>
      <RecognitionLanguage settings={props.settings} update={update} api={props.api}/>
    </SettingsSection>
    <SettingsSection title={t("自動処理")}>
      <SettingRow title={t("録音中に確定した発話を初版として保存")} setting="workspace.liveTranscriptDraft"
        description={t("字幕の表示や翻訳とは別に、録音元すべてを認識します。停止後の文字起こしは次の版になります。")}>
        <input aria-describedby="workspace.liveTranscriptDraft" type="checkbox" role="switch" checked={props.settings.liveDraft || props.settings.liveCanvas} disabled={props.settings.liveCanvas} onChange={event=>update({liveDraft:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("録音停止後に文字起こしする")} setting="workspace.automaticProcessing">
        <input type="checkbox" role="switch" checked={props.settings.autoTranscribe} onChange={event=>update({autoTranscribe:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("音声解析が進まないときの待機時間")} setting="meetings.stallTimeout"
        description={t("処理が進んでいる間は停止しません。停止した録音は会議の「文字起こし」から再試行できます。")}>
        <select aria-describedby="meetings.stallTimeout" value={String(props.settings.stallMinutes)} onChange={event=>update({stallMinutes:Number(event.currentTarget.value)})}>
          {speechStallMinutes.map(minutes=><option value={minutes}>{minutes}{t("分")}</option>)}
        </select>
      </SettingRow>
      <SettingRow title={t("通話終了時に録音を自動停止")} setting="meetings.automaticStop"
        description={props.settings.autoStop && t("30秒以上検知した通話が対象です。ブラウザでは会議ウィンドウの確認に画面収録権限が必要です。対面の会議は手動で停止してください。")}>
        <input aria-describedby={props.settings.autoStop ? "meetings.automaticStop" : undefined} type="checkbox" role="switch" checked={props.settings.autoStop} onChange={event=>update({autoStop:event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function ScreenshotSettings(props:Props<RecordingPreferences & {analyzeCaptures:boolean}>) {
  const {update}=props;
  const t=createTranslator();
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("スクリーンショット")}</legend>
    {props.settings.analyzeCaptures && <small>{t("撮影画像を AI に送信")} · {t("撮影後に画像を自動解析")}</small>}
    <SettingsSection title={t("自動撮影")}>
      <SettingRow title={t("次の録音から主画面全体を自動撮影")} setting="meetings.screenshotInterval"
        description={t("オフでも録音中に主画面またはウィンドウを選んで開始できます（間隔 20 秒）。")}>
        <select aria-describedby="meetings.screenshotInterval" value={String(props.settings.screenshotInterval)} onChange={event=>update({screenshotInterval:Number(event.currentTarget.value)})}>
          <option value={0}>{t("オフ")}</option>{[5,10,20,30,60,120,300].map(seconds=><option value={seconds}>{seconds} {t("秒ごと")}</option>)}
        </select>
      </SettingRow>
      <SettingRow title={t("「参加して録音」で会議ウィンドウを自動撮影")} setting="meetings.screenshotWindow"
        description={<>{t("主画面の代わりに参加先のウィンドウだけを撮影します。間隔がオフなら 20 秒です。特定できないときは録音中に手動で選べます。")}
          {props.settings.liveCanvas && <strong>{t("新しい画像はライブ Canvas にも送信されます。")}</strong>}</>}>
        <input aria-describedby="meetings.screenshotWindow" type="checkbox" role="switch" name="screenshotWindow" checked={props.settings.screenshotWindow} onChange={event=>update({screenshotWindow:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("画面の変化が落ち着いたら間隔を待たずに撮影")} setting="meetings.adaptiveScreenshots">
        <input type="checkbox" role="switch" checked={props.settings.screenshotAdaptive} onChange={event=>update({screenshotAdaptive:event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={t("共有コンテンツ")} description={t("原画像は Mac に残ります。範囲が検出できない場合は撮影対象全体を使用します。")}>
      <SettingRow title={t("共有コンテンツの範囲を優先して変化を判定")} setting="meetings.screenshotSharedRegion">
        <input type="checkbox" role="switch" checked={props.settings.screenshotShared} onChange={event=>update({screenshotShared:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("検出した共有コンテンツを自動で切り抜く")} setting="meetings.screenshotCrop">
        <input type="checkbox" role="switch" checked={props.settings.screenshotCrop} onChange={event=>update({screenshotCrop:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("自動撮影で保存する画面の変化量")} setting="meetings.screenshotThreshold">
        <select value={String(props.settings.screenshotChange)} onChange={event=>update({screenshotChange:Number(event.currentTarget.value)})}>
          {[5,10,20,30,50].map(value=><option value={value}>{value}{t("% 以上")}</option>)}
        </select>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={t("保存形式")}>
    <label data-setting="meetings.screenshotFormat">{t("保存形式")}<select value={props.settings.screenshotFormat}
      onChange={event=>update({screenshotFormat:event.currentTarget.value as ScreenshotFormat})}>
      {screenshotFormatNames.map(format=><option value={format}>{screenshotFormats[format].label}</option>)}
    </select></label>
    <label data-setting="meetings.screenshotQuality">{t("画質")}<select value={String(props.settings.screenshotQuality)}
      disabled={!screenshotFormats[props.settings.screenshotFormat].lossy} onChange={event=>update({screenshotQuality:Number(event.currentTarget.value)})}>
      {screenshotQualities.map(quality=><option value={quality}>{quality}</option>)}
    </select></label>
    <small>{t("手動撮影と切り抜きにはすぐ、自動撮影には次の録音から適用します。保存済みの画像は変換しません。PNG は画質を落とさず保存します。")}</small>
    </SettingsSection>
  </fieldset>;
}
