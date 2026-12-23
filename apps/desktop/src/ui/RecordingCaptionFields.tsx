import { Captions, ChevronDown, Languages, LoaderCircle } from "lucide-react";
import { SpeechOptions } from "./SpeechOptions";
import { language, translate } from "./language";

type Props = {
  enabled:boolean; toggle?:()=>void; locale:string; locales?:string[]; fallback?:string;
  pending?:boolean; panel?:boolean; disabled?:boolean; change:(value:string)=>void;
};

export function RecordingCaptionFields({enabled,toggle,locale,locales,fallback,pending,panel,disabled,change}:Props) {
  const active=fallback===undefined;
  const label=translate(active ? "字幕言語 · 今回の録音のみ" : "字幕の認識言語");
  const name=locale==="off" ? translate("オフ") : locale
    ? new Intl.DisplayNames(language(),{type:"language"}).of(locale.split("-")[0]!) : fallback;
  return <>
    {!panel && <label className="caption-switch"><Captions/>{translate("ライブ字幕")}
      <input name={active ? "liveCaptionEnabled" : "defaultCaptions"} role="switch" type="checkbox" checked={enabled}
        disabled={!toggle || pending || disabled} onChange={toggle}/>
    </label>}
    {locales && <label className="caption-language" aria-description={label} aria-busy={pending}>
      {pending ? <LoaderCircle aria-hidden/> : panel ? <Captions aria-hidden/> : <Languages aria-hidden/>}
      <span aria-hidden>{pending ? translate("切り替え中…") : name}</span>
      <ChevronDown aria-hidden/>
      <select aria-label={label} name={active ? "liveCaptions" : "captions"} value={locale} disabled={pending || disabled}
        onChange={({target})=>change(target.value)}>
        {active ? <option value="off">{translate("オフ")}</option> : <option value="">{fallback}</option>}
        <SpeechOptions locales={locales}/>
      </select>
    </label>}
  </>;
}
