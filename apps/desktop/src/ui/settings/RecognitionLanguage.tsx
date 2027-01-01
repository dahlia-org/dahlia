import { useRef, useState } from "react";
import { Check, ChevronRight, Languages, RotateCcw, Search } from "lucide-react";
import { defaultRecognition, recognitionLocales, speechLanguage, type Recognition, type SpeechCatalog } from "../../contract/recognition";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import { SpeechOptions, type useSpeechCatalog } from "../SpeechOptions";
import { language, translate } from "../language";
import { languageOptions } from "./recognition-options";
import "./recognition.css";

export type SpeechState = ReturnType<typeof useSpeechCatalog>;
type Props = {
  speech:SpeechState; settings:RecordingPreferences; update:(patch:Partial<RecordingPreferences>)=>void;
};

export function RecognitionLanguage({speech:{catalog,refresh},settings,update}:Props) {
  const {recognition,locale} = settings;
  const {automatic,scope,selected} = recognition;
  const [open,expand] = useState(false);
  const heading = useRef<HTMLButtonElement>(null);
  const names = new Intl.DisplayNames(language(),{type:"language"});
  const summary = new Intl.ListFormat(language(),{type:"unit",style:"long"}).format(selected.map(region=>names.of(speechLanguage(region)) ?? region));
  const options = recognitionLocales(catalog?.locales ?? [],recognition);
  const available = new Set(recognitionLocales(catalog?.detectable ?? [],recognition).map(speechLanguage));
  function edit(patch:Partial<Recognition>) { update({recognition:{...recognition,...patch}}); }
  function close() { expand(false);heading.current?.focus(); }
  return <div className="recognition-language">
    <label data-setting="meetings.transcriptionLanguage">{automatic ? translate("自動判定の優先言語") : translate("文字起こしの言語")}
      <select value={locale} onChange={event=>update({locale:event.target.value})}>
        <SpeechOptions locales={recognitionLocales(catalog?.locales ?? [],recognition,locale)}/>
      </select>
    </label>
    <label data-setting="meetings.automaticLanguageDetection" className="recognition-auto">
      <input type="checkbox" role="switch" checked={automatic} onChange={event=>edit({automatic:event.target.checked})}/>
      {translate("録音停止後、区間ごとに言語を自動判定")}
    </label>
    {automatic && <small>{translate("この Mac にある Apple Speech の言語を使います。短い発話は直前の言語を優先します。")}</small>}
    <div data-setting="appearance.languageScope" className="recognition-scope">
      <div data-setting="appearance.enabledLanguages">
        <button ref={heading} type="button" className="quiet recognition-heading" aria-expanded={open} onClick={()=>expand(!open)}>
          <Languages aria-hidden/><span>{translate("認識言語の候補")}</span>
          <bdi aria-description={scope==="all" ? undefined : summary}>{scope==="all" ? translate("すべての対応言語") : summary}</bdi>
          <ChevronRight aria-hidden/>
        </button>
      </div>
      {open && catalog && <LanguageEditor catalog={catalog} recognition={recognition} edit={edit} close={close}/>}
      {!catalog && <small role="status">{translate("この Mac の言語を確認中…")}</small>}
      {catalog && !catalog.verified && <div className="recognition-warning"><small>{translate("対応言語を取得できないため、基本の候補を表示しています。")}</small>
        <button className="quiet" type="button" onClick={refresh}>{translate("再試行")}</button></div>}
    </div>
    {catalog?.verified && !options.includes(locale) && <small>{translate("候補外の指定言語は、変更するまで維持されます。")}</small>}
    {catalog?.verified && automatic && <small role={available.size ? undefined : "alert"}>
      {available.size ? translate("自動判定で使う言語　{0}",new Intl.ListFormat(language(),{type:"unit"}).format(
        [...available].map(code=>names.of(code) ?? code))) : translate("候補の言語がこの Mac にありません。言語を指定して文字起こしすると、Apple Speech の言語データを取得できます。")}
    </small>}
  </div>;
}

type EditorProps = {catalog:SpeechCatalog; recognition:Recognition; edit:(patch:Partial<Recognition>)=>void; close:()=>void};

function LanguageEditor({catalog,recognition:{scope,selected},edit,close}:EditorProps) {
  const [query,search] = useState("");
  const input = useRef<HTMLInputElement>(null);
  const options = languageOptions(catalog,selected,language(),query);
  return <div className="recognition-editor" onKeyDown={event=>{
    if (event.nativeEvent.isComposing) return;
    if (event.key==="Enter" && event.target===input.current) event.preventDefault();
    if (event.key!=="Escape") return;
    event.preventDefault();event.stopPropagation();
    if (query) {search("");input.current?.focus();} else close();
  }}>
    <div className="recognition-range" role="group" aria-label={translate("認識言語の範囲")}>
      <button type="button" aria-pressed={scope==="selected"} onClick={()=>edit({scope:"selected"})}>{translate("選んだ言語")}</button>
      <button type="button" aria-pressed={scope==="all"} onClick={()=>edit({scope:"all"})}>{translate("すべての対応言語")}</button>
    </div>
    <small>{translate("文字起こし、ライブ字幕、自動判定で使う候補です。翻訳先は変わりません。")}</small>
    {scope==="selected" && <>
      <div className="recognition-search"><Search aria-hidden/><input type="search" ref={input} value={query}
        placeholder={translate("言語名や地域で検索")} aria-label={translate("言語名や地域で検索")} onChange={event=>search(event.target.value)}/></div>
      <div className="recognition-options" role="group" aria-label={translate("認識言語の候補")}>
        {options.map(({code,name,preferred,enabled,detectable})=><button type="button" key={code} data-language={code}
          aria-pressed={enabled} disabled={enabled && selected.length===1}
          onClick={()=>edit({selected:enabled ? selected.filter(locale=>locale!==preferred) : [...selected,preferred]})}>
          <span>{name}{detectable===false && <small>{translate("未インストール")}</small>}</span>
          {enabled && <Check aria-hidden/>}
        </button>)}
        {!options.length && <small role="status">{translate("一致する言語がありません。")}</small>}
      </div>
      <div className="recognition-footer"><small aria-live="polite">{translate("{0}言語を選択中 · 最低1言語",selected.length)}</small>
        <button type="button" className="quiet" onClick={()=>{edit({selected:[...defaultRecognition.selected]});search("");}}>
          <RotateCcw aria-hidden/>{translate("日本語と英語に戻す")}
        </button>
      </div>
    </>}
  </div>;
}
