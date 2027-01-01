import { Captions, ChevronDown, Languages, LoaderCircle } from "lucide-react";
import { SpeechOptions } from "./SpeechOptions";
import { language, translate } from "./language";

type Props = {
  enabled:boolean; toggle?:()=>void; locale:string; locales?:string[];
  pending?:boolean; disabled?:boolean; change:(value:string)=>void;
};

export function RecordingCaptionFields({enabled,toggle,locale,locales,pending,disabled,change}:Props) {
  const label=translate("字幕言語 · 今回の録音のみ");
  const name=locale==="auto" ? translate("自動判定") : locale==="off" ? translate("オフ") : new Intl.DisplayNames(language(),{type:"language"}).of(locale.split("-")[0]!);
  return <>
    <label className="caption-switch"><Captions/>{translate("ライブ字幕")}
      <input name="liveCaptionEnabled" role="switch" type="checkbox" checked={enabled}
        disabled={!toggle || pending || disabled} onChange={toggle}/>
    </label>
    {locales && <label className="caption-language" aria-description={label} aria-busy={pending}>
      {pending ? <LoaderCircle aria-hidden/> : <Languages aria-hidden/>}
      <span aria-hidden>{pending ? translate("切り替え中…") : name}</span>
      <ChevronDown aria-hidden/>
      <select aria-label={label} name="liveCaptions" value={locale} disabled={pending || disabled}
        onChange={({target})=>change(target.value)}>
        <SpeechOptions locales={locales}/>
      </select>
    </label>}
  </>;
}
