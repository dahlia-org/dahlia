import { Captions, Languages } from "lucide-react";
import type { DeviceRequests } from "../../contract/media";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { RequestClient } from "../../contract/request";
import { captionDetectionLocales, recognitionLocales } from "../../contract/recognition";
import { translationOptions } from "./recognition-options";
import { SpeechOptions, type useSpeechCatalog } from "../SpeechOptions";
import { language, translate } from "../language";
import { CaptionReadiness } from "./CaptionReadiness";
import { SettingRow, SettingsSection } from "./SettingRow";
import "./subtitles.css";

type Props = {
  api: Pick<RequestClient<DeviceRequests>,"captionLanguages">;
  settings: RecordingPreferences;
  update: (patch: Partial<RecordingPreferences>) => void;
  disabled: boolean;
  speech:ReturnType<typeof useSpeechCatalog>;
};

export function SubtitleSettings({api, settings, update, disabled, speech:{catalog,refresh}}: Props) {
  const locales=catalog?.locales ?? [];
  const automatic=settings.subtitleLocale==="auto";
  const includeMic = settings.subtitleSource !== "system";
  const languages=automatic ? captionDetectionLocales(catalog?.verified ? catalog.detectable : [],settings.recognition,settings.locale)
    : [settings.subtitleLocale || settings.locale];
  const target = settings.translateCaptions ? settings.translateTo : undefined;
  const names = new Intl.DisplayNames(language(), {type:"language"});
  const defaultName = names.of(settings.locale.split("-")[0]!) ?? settings.locale;
  return <fieldset disabled={disabled} className="details subtitle-settings">
    <legend>{translate("ライブ字幕と翻訳")}</legend>
    <SettingsSection>
      <SettingRow title={<><Captions aria-hidden/>{translate("録音開始時に字幕を表示")}</>} setting="meetings.liveSubtitles">
        <input type="checkbox" role="switch" checked={settings.live} onChange={event=>update({live:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("字幕とライブ初版の認識言語")} setting="meetings.liveSubtitleLanguage">
        <select value={settings.subtitleLocale} onChange={event=>update({subtitleLocale:event.target.value})}>
          <option value="auto">{translate("自動判定")}</option>
          <option value="">{translate("既定 · {0}",defaultName)}</option>
          <SpeechOptions locales={recognitionLocales(locales,settings.recognition,automatic ? undefined : settings.subtitleLocale)}/>
        </select>
      </SettingRow>
      <SettingRow title={translate("マイクの音声を字幕に含める")} description={translate("両方の音源を録音するとき")} setting="meetings.subtitleSource">
        <input type="checkbox" role="switch" checked={includeMic} onChange={event=>update({subtitleSource:event.target.checked ? "both" : "system"})}/>
      </SettingRow>
      {includeMic && <SettingRow title={translate("Mac の音声も字幕に含める")}>
        <input type="checkbox" role="switch" name="includeMacAudio" checked={settings.subtitleSource==="both"}
          onChange={event=>update({subtitleSource:event.target.checked ? "both" : "mic"})}/>
      </SettingRow>}
      <div className="subtitle-count" data-setting="meetings.subtitleSegments" role="group" aria-label={translate("表示する発話数")}>
        <span>{translate("表示する発話数")}</span>
        <div>{[1,2,3,4,5].map(count=><button type="button" key={count} aria-pressed={settings.subtitleSegments===count}
          onClick={()=>update({subtitleSegments:count})}>{count}</button>)}</div>
      </div>
    </SettingsSection>
    <SettingsSection>
      <SettingRow title={<><Languages aria-hidden/>{translate("字幕に翻訳を添える")}</>} setting="meetings.subtitleTranslation">
        <input type="checkbox" role="switch" checked={settings.translateCaptions} onChange={event=>update({translateCaptions:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("字幕の翻訳先")} setting="meetings.subtitleTranslationLanguage">
        <select value={settings.translateTo} onChange={event=>update({translateTo:event.target.value})}>
          {translationOptions(locales,settings.translateTo,language()).map(({locale,name})=><option key={locale} value={locale}>{name}</option>)}
        </select>
      </SettingRow>
    </SettingsSection>
    {automatic && <small>{translate("字幕は随時更新し、この Mac にある最大2言語から約20秒ごとに次の区間の言語を選びます。短い言語の切り替えには追従しないことがあります。")}</small>}
    {!catalog && <small>{translate("この Mac の言語を確認中…")}</small>}
    {catalog && !languages.length && <div className="caption-readiness">
      <small>{catalog.verified ? translate("候補の言語がこの Mac にありません。言語を指定して文字起こしすると、Apple Speech の言語データを取得できます。") : translate("言語の状態を確認できませんでした。")}</small>
      <button className="quiet" type="button" onClick={refresh}>{translate("再確認")}</button>
    </div>}
    {catalog && languages.map(id=>
      <CaptionReadiness key={`${id}:${target ?? ""}`} refresh={refresh} inspect={api.captionLanguages} locale={id} target={target}/>)}
    <small>{translate("次の録音から適用します。録音中も字幕をオン・オフできます。字幕と訳文は保存されません。")}</small>
  </fieldset>;
}
