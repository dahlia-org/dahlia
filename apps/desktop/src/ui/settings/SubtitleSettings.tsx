import { Captions, Languages } from "lucide-react";
import type { DeviceRequests } from "../../contract/media";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { RequestClient } from "../../contract/request";
import { recognitionLocales } from "../../contract/recognition";
import { translationOptions } from "./recognition-options";
import { SpeechOptions } from "../SpeechOptions";
import { language, translate } from "../language";
import { CaptionReadiness } from "./CaptionReadiness";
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
    <div className="subtitle-group">
      <label data-setting="meetings.liveSubtitles" className="subtitle-toggle">
        <Captions aria-hidden/>{translate("録音開始時に字幕を表示")}
        <input type="checkbox" checked={settings.live} onChange={event=>update({live:event.target.checked})}/>
      </label>
      <label data-setting="meetings.liveSubtitleLanguage">{translate("字幕の認識言語")}
        <select value={settings.subtitleLocale} onChange={event=>update({subtitleLocale:event.target.value})}>
          <option value="">{translate("既定 · {0}",defaultName)}</option>
          <SpeechOptions locales={recognitionLocales(locales,settings.recognition,settings.subtitleLocale)}/>
        </select>
      </label>
      <label data-setting="meetings.subtitleSource">
        <span>{translate("字幕の対象")}<small>{translate("両方の音源を録音するとき")}</small></span>
        <select value={settings.subtitleSource} onChange={event=>update({subtitleSource:event.target.value as RecordingPreferences["subtitleSource"]})}>
          <option value="both">{translate("マイクと Mac の音声")}</option><option value="mic">{translate("マイクのみ")}</option>
          <option value="system">{translate("Mac の音声のみ")}</option>
        </select>
      </label>
      <div className="subtitle-count" data-setting="meetings.subtitleSegments" role="group" aria-label={translate("表示する発話数")}>
        <span>{translate("表示する発話数")}</span>
        <div>{[1,2,3,4,5].map(count=><button type="button" key={count} aria-pressed={settings.subtitleSegments===count}
          onClick={()=>update({subtitleSegments:count})}>{count}</button>)}</div>
      </div>
    </div>
    <div className="subtitle-group">
      <label data-setting="meetings.subtitleTranslation" className="subtitle-toggle">
        <Languages aria-hidden/>{translate("字幕に翻訳を添える")}
        <input type="checkbox" checked={settings.translateCaptions} onChange={event=>update({translateCaptions:event.target.checked})}/>
      </label>
      <label data-setting="meetings.subtitleTranslationLanguage">{translate("字幕の翻訳先")}
        <select value={settings.translateTo} onChange={event=>update({translateTo:event.target.value})}>
          {translationOptions(locales,settings.translateTo,language()).map(({locale,name})=><option key={locale} value={locale}>{name}</option>)}
        </select>
      </label>
    </div>
    <CaptionReadiness key={`${locale}:${target ?? ""}`} inspect={api.captionLanguages} locale={locale} target={target}/>
    <small>{translate("次の録音から適用します。録音中も字幕をオン・オフできます。字幕と訳文は保存されません。")}</small>
  </fieldset>;
}
