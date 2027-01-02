import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { Captions, CheckCircle2, CircleAlert, Languages, RefreshCw } from "@lucide/solid";
import type { CaptionLanguages, CaptionLanguageStatus, DeviceRequests } from "../../contract/media";
import type { PreferenceRequests } from "../../contract/preferences";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import { captionDetectionLocales, recognitionLocales, speechLanguage } from "../../contract/recognition";
import type { RequestClient } from "../../contract/request";
import { createLanguage, createTranslator } from "../language";
import { guidance } from "./caption-guidance";
import { createSpeechCatalog, SpeechOptions } from "./RecognitionLanguage";
import { translationOptions } from "./recognition-options";
import { SettingRow, SettingsSection } from "./SettingRow";
import "./subtitles.css";

type Props={
  api:RequestClient<Pick<DeviceRequests,"captionLanguages"> & Pick<PreferenceRequests,"speechCatalog">>;
  settings:RecordingPreferences;update:(patch:Partial<RecordingPreferences>)=>void;disabled:boolean;
};

export function SubtitleSettings(props:Props) {
  const t=createTranslator(),language=createLanguage();
  const {catalog,refresh}=createSpeechCatalog(props.api);
  const {update}=props;
  const automatic=()=>props.settings.subtitleLocale==="auto";
  const mic=()=>props.settings.subtitleSource!=="system";
  const languages=createMemo(()=>!catalog() ? [] : automatic()
    ? captionDetectionLocales(catalog()!.verified ? catalog()!.detectable : [],props.settings.recognition,props.settings.locale)
    : [props.settings.subtitleLocale || props.settings.locale]);
  const target=createMemo(()=>props.settings.translateCaptions ? props.settings.translateTo : undefined);
  const names=createMemo(()=>new Intl.DisplayNames(language(),{type:"language"}));
  const translations=createMemo(()=>translationOptions(catalog()?.locales ?? [],props.settings.translateTo,language()));
  return <fieldset disabled={props.disabled} class="details subtitle-settings">
    <legend>{t("ライブ字幕と翻訳")}</legend>
    <SettingsSection>
      <SettingRow title={<><Captions aria-hidden="true"/>{t("録音開始時に字幕を表示")}</>} setting="meetings.liveSubtitles">
        <input type="checkbox" role="switch" checked={props.settings.live} onChange={event=>update({live:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("字幕とライブ初版の認識言語")} setting="meetings.liveSubtitleLanguage">
        <select onChange={event=>update({subtitleLocale:event.currentTarget.value})}>
          <option value="auto" selected={automatic()}>{t("自動判定")}</option>
          <option value="" selected={!props.settings.subtitleLocale}>{t("既定 · {0}",names().of(props.settings.locale.split("-")[0]!) ?? props.settings.locale)}</option>
          <SpeechOptions locales={recognitionLocales(catalog()?.locales ?? [],props.settings.recognition,automatic() ? undefined : props.settings.subtitleLocale)} value={props.settings.subtitleLocale}/>
        </select>
      </SettingRow>
      <SettingRow title={t("マイクの音声を字幕に含める")} description={t("両方の音源を録音するとき")} setting="meetings.subtitleSource">
        <input type="checkbox" role="switch" checked={mic()} onChange={event=>update({subtitleSource:event.currentTarget.checked ? "both" : "system"})}/>
      </SettingRow>
      <Show when={mic()}><SettingRow title={t("Mac の音声も字幕に含める")}>
        <input type="checkbox" role="switch" name="includeMacAudio" checked={props.settings.subtitleSource==="both"}
          onChange={event=>update({subtitleSource:event.currentTarget.checked ? "both" : "mic"})}/>
      </SettingRow></Show>
      <div class="subtitle-count" data-setting="meetings.subtitleSegments" role="group" aria-label={t("表示する発話数")}>
        <span>{t("表示する発話数")}</span>
        <div>{[1,2,3,4,5].map(count=><button type="button" aria-pressed={props.settings.subtitleSegments===count ? "true":"false"}
          onClick={()=>update({subtitleSegments:count})}>{count}</button>)}</div>
      </div>
    </SettingsSection>
    <SettingsSection>
      <SettingRow title={<><Languages aria-hidden="true"/>{t("字幕に翻訳を添える")}</>} setting="meetings.subtitleTranslation">
        <input type="checkbox" role="switch" checked={props.settings.translateCaptions} onChange={event=>update({translateCaptions:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("字幕の翻訳先")} setting="meetings.subtitleTranslationLanguage">
        <select onChange={event=>update({translateTo:event.currentTarget.value})}>
          <For each={translations()} keyed={item=>item.locale}>{item=>
            <option value={item().locale} selected={props.settings.translateTo===item().locale}>{item().name}</option>}
          </For>
        </select>
      </SettingRow>
    </SettingsSection>
    <Show when={automatic()}><small>{t("字幕は随時更新し、この Mac にある最大2言語から約20秒ごとに次の区間の言語を選びます。短い言語の切り替えには追従しないことがあります。")}</small></Show>
    <Show when={catalog()} fallback={<small>{t("この Mac の言語を確認中…")}</small>}>
      <For each={languages()} fallback={<div class="caption-readiness">
        <small>{catalog()?.verified ? t("候補の言語がこの Mac にありません。言語を指定して文字起こしすると、Apple Speech の言語データを取得できます。") : t("言語の状態を確認できませんでした。")}</small>
        <button class="quiet" type="button" onClick={refresh}>{t("再確認")}</button></div>}>{locale=>
        <CaptionReadiness api={props.api} locale={locale} target={target()} refresh={refresh}/>}</For>
    </Show>
    <small>{t("次の録音から適用します。録音中も字幕をオン・オフできます。字幕と訳文は保存されません。")}</small>
  </fieldset>;
}

function CaptionReadiness(props:CaptionLanguages & Pick<Props,"api"> & {refresh:()=>void}) {
  const t=createTranslator(),language=createLanguage();
  const [status,show]=createSignal<CaptionLanguageStatus|null>();
  const source=()=>props.locale.split("-")[0]!;
  const target=()=>props.target?.split("-")[0];
  const names=createMemo(()=>new Intl.DisplayNames(language(),{type:"language"}));
  const ready=()=>status()?.speech==="installed" && (!props.target || status()?.translation==="installed");
  const hint=()=>{language();return guidance(status(),source()===target());};
  createEffect(()=>[props.locale,props.target] as const,([locale,target])=>{
    show(undefined);
    let active=true;
    const timer=setTimeout(()=>{
      void props.api.captionLanguages({locale,target}).then(value=>{if (active) show(value);},()=>{if (active) show(null);});
    },200);
    return ()=>{active=false;clearTimeout(timer);};
  });
  return <div class="caption-readiness" aria-busy={status()===undefined ? "true":"false"}>
    <div aria-live="polite">
      <strong><Show when={status()!==undefined}>{ready() ? <CheckCircle2 aria-hidden="true"/> : <CircleAlert aria-hidden="true"/>}</Show>
        {names().of(speechLanguage(props.locale))}{target() && source()!==target() && " → "+names().of(target()!)}
      </strong>
      <small>{hint()}</small>
    </div>
    <button class="quiet" type="button" disabled={status()===undefined} onClick={props.refresh}>
      <RefreshCw aria-hidden="true"/>{t("再確認")}
    </button>
  </div>;
}
