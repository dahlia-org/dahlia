import { Captions, Languages } from "lucide-react";
import type { DeviceRequests } from "../../contract/media";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { RequestClient } from "../../contract/request";
import { recognitionLocales } from "../../contract/recognition";
import { translationOptions } from "./recognition-options";
import { SpeechOptions } from "../SpeechOptions";
import { language, translate } from "../language";
import { CaptionReadiness } from "./CaptionReadiness";
import { SettingRow, SettingsSection } from "./SettingRow";
import "./subtitles.css";

type Props = {
  api: Pick<RequestClient<DeviceRequests>,"captionLanguages">;
  settings: RecordingPreferences;
  update: (patch: Partial<RecordingPreferences>) => void;
  disabled: boolean;
  locales:string[];
};

export function SubtitleSettings({api, settings, update, disabled, locales}: Props) {
  const locale = settings.subtitleLocale || settings.locale;
  const target = settings.translateCaptions ? settings.translateTo : undefined;
  const names = new Intl.DisplayNames(language(), {type:"language"});
  const defaultName = names.of(settings.locale.split("-")[0]!) ?? settings.locale;
  return <fieldset disabled={disabled} className="details subtitle-settings">
    <legend>{translate("ライブ字幕と翻訳")}</legend>
    <SettingsSection>
      <SettingRow title={<><Captions aria-hidden/>{translate("録音開始時に字幕を表示")}</>} setting="meetings.liveSubtitles">
        <input type="checkbox" role="switch" checked={settings.live} onChange={event=>update({live:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("字幕の認識言語")} setting="meetings.liveSubtitleLanguage">
        <select value={settings.subtitleLocale} onChange={event=>update({subtitleLocale:event.target.value})}>
          <option value="">{translate("既定 · {0}",defaultName)}</option>
          <SpeechOptions locales={recognitionLocales(locales,settings.recognition,settings.subtitleLocale)}/>
        </select>
      </SettingRow>
      <SettingRow title={translate("字幕の対象")} description={translate("両方の音源を録音するとき")} setting="meetings.subtitleSource">
        <select value={settings.subtitleSource} onChange={event=>update({subtitleSource:event.target.value as RecordingPreferences["subtitleSource"]})}>
          <option value="both">{translate("マイクと Mac の音声")}</option><option value="mic">{translate("マイクのみ")}</option>
          <option value="system">{translate("Mac の音声のみ")}</option>
        </select>
      </SettingRow>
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
    <CaptionReadiness key={`${locale}:${target ?? ""}`} inspect={api.captionLanguages} locale={locale} target={target}/>
    <small>{translate("次の録音から適用します。録音中も字幕をオン・オフできます。字幕と訳文は保存されません。")}</small>
  </fieldset>;
}
