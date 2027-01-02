import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { Check, ChevronRight, Languages, RotateCcw, Search } from "@lucide/solid";
import { defaultRecognition, fallbackLocales, recognitionLocales, speechLanguage, type Recognition } from "../../contract/recognition";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { PreferenceRequests } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { createLanguage, createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import { languageOptions } from "./recognition-options";
import "./recognition.css";

type API=RequestClient<Pick<PreferenceRequests,"speechCatalog">>;

export function createSpeechCatalog(api:API) {
  const [catalog,show]=createSignal<PreferenceRequests["speechCatalog"]["response"]>();
  const request=latestRequest();
  onCleanup(request.cancel);
  function refresh() {
    show(undefined);
    void request.run(()=>api.speechCatalog({}),show,()=>show({locales:fallbackLocales,detectable:fallbackLocales,verified:false,choices:[]}));
  }
  createEffect(()=>true,refresh);
  return {catalog,refresh};
}

export function SpeechOptions(props:{locales:string[];value:string}) {
  const language=createLanguage(),t=createTranslator();
  const names=createMemo(()=>new Intl.DisplayNames(language(),{type:"language"}));
  return <For each={props.locales}>{locale=>
    <option value={locale} selected={props.value===locale}>{locale==="auto" ? t("自動判定") : names().of(locale)}</option>}
  </For>;
}

type Props={api:API;settings:RecordingPreferences;update:(patch:Partial<RecordingPreferences>)=>void};

export function RecognitionLanguage(props:Props) {
  const {catalog,refresh}=createSpeechCatalog(props.api);
  const t=createTranslator(),language=createLanguage();
  const [open,expand]=createSignal(false);
  const [query,search]=createSignal("");
  let heading!:HTMLButtonElement,input!:HTMLInputElement;
  const recognition=createMemo(()=>props.settings.recognition);
  const selected=()=>recognition().selected;
  const all=()=>recognition().scope==="all";
  const summary=createMemo(()=>{
    const names=new Intl.DisplayNames(language(),{type:"language"});
    return new Intl.ListFormat(language(),{type:"unit",style:"long"}).format(selected().map(region=>names.of(speechLanguage(region)) ?? region));
  });
  const locales=()=>catalog()?.locales ?? [];
  const available=createMemo(()=>[...new Set(recognitionLocales(catalog()?.detectable ?? [],recognition()).map(speechLanguage))]);
  const options=createMemo(()=>open() && !all() && catalog() ? languageOptions(catalog()!,selected(),language(),query()) : []);
  function edit(patch:Partial<Recognition>) {props.update({recognition:{...recognition(),...patch}});}
  function close() {expand(false);search("");heading.focus();}
  return <div class="recognition-language">
    <label data-setting="meetings.transcriptionLanguage">{t(recognition().automatic ? "自動判定の優先言語" : "文字起こしの言語")}
      <select onChange={event=>props.update({locale:event.currentTarget.value})}>
        <SpeechOptions locales={recognitionLocales(locales(),recognition(),props.settings.locale)} value={props.settings.locale}/>
      </select>
    </label>
    <label data-setting="meetings.automaticLanguageDetection" class="recognition-auto">
      <input type="checkbox" role="switch" checked={recognition().automatic} onChange={event=>edit({automatic:event.currentTarget.checked})}/>
      {t("録音停止後、区間ごとに言語を自動判定")}
    </label>
    {recognition().automatic && <small>{t("この Mac にある Apple Speech の言語を使います。短い発話は直前の言語を優先します。")}</small>}
    <div data-setting="appearance.languageScope" class="recognition-scope">
      <div data-setting="appearance.enabledLanguages">
        <button ref={heading} type="button" class="quiet recognition-heading" aria-expanded={open() ? "true":"false"} onClick={()=>open() ? close() : expand(true)}>
          <Languages aria-hidden="true"/><span>{t("認識言語の候補")}</span>
          <bdi aria-description={all() ? undefined : summary()}>{all() ? t("すべての対応言語") : summary()}</bdi>
          <ChevronRight aria-hidden="true"/>
        </button>
      </div>
      <Show when={open() && catalog()}>
        <div class="recognition-editor" onKeyDown={event=>{
          if (event.isComposing || event.keyCode===229) return;
          if (event.key==="Enter" && event.target===input) event.preventDefault();
          if (event.key!=="Escape") return;
          event.preventDefault();event.stopPropagation();
          if (query() && !all()) {search("");input.focus();} else close();
        }}>
          <div class="recognition-range" role="group" aria-label={t("認識言語の範囲")}>
            <button type="button" aria-pressed={all() ? "false":"true"} onClick={()=>edit({scope:"selected"})}>{t("選んだ言語")}</button>
            <button type="button" aria-pressed={all() ? "true":"false"} onClick={()=>edit({scope:"all"})}>{t("すべての対応言語")}</button>
          </div>
          <small>{t("文字起こし、ライブ字幕、自動判定で使う候補です。翻訳先は変わりません。")}</small>
          <Show when={!all()}>
            <div class="recognition-search"><Search aria-hidden="true"/><input type="search" ref={input} value={query()}
              placeholder={t("言語名や地域で検索")} aria-label={t("言語名や地域で検索")} onInput={event=>search(event.currentTarget.value)}/></div>
            <div class="recognition-options" role="group" aria-label={t("認識言語の候補")}>
              <For each={options()} keyed={item=>item.code} fallback={<small role="status">{t("一致する言語がありません。")}</small>}>{item=>
                <button type="button" data-language={item().code} aria-pressed={item().enabled ? "true":"false"}
                  disabled={item().enabled && selected().length===1}
                  onClick={()=>edit({selected:item().enabled ? selected().filter(locale=>locale!==item().preferred) : [...selected(),item().preferred]})}>
                  <span>{item().name}{item().detectable===false && <small>{t("未インストール")}</small>}</span>
                  {item().enabled && <Check aria-hidden="true"/>}
                </button>}
              </For>
            </div>
            <div class="recognition-footer"><small aria-live="polite">{t("{0}言語を選択中 · 最低1言語",selected().length)}</small>
              <button type="button" class="quiet" onClick={()=>{edit({selected:[...defaultRecognition.selected]});search("");}}>
                <RotateCcw aria-hidden="true"/>{t("日本語と英語に戻す")}
              </button>
            </div>
          </Show>
        </div>
      </Show>
      <Show when={catalog()} fallback={<small role="status">{t("この Mac の言語を確認中…")}</small>}>{data=>
        <Show when={!data().verified}><div class="recognition-warning"><small>{t("対応言語を取得できないため、基本の候補を表示しています。")}</small>
          <button class="quiet" type="button" onClick={refresh}>{t("再試行")}</button></div></Show>}
      </Show>
    </div>
    {catalog()?.verified && !recognitionLocales(locales(),recognition()).includes(props.settings.locale) && <small>{t("候補外の指定言語は、変更するまで維持されます。")}</small>}
    {catalog()?.verified && recognition().automatic &&
      <small role={available().length ? undefined : "alert"}>{available().length ? t("自動判定で使う言語　{0}",new Intl.ListFormat(language(),{type:"unit"}).format(
        available().map(code=>new Intl.DisplayNames(language(),{type:"language"}).of(code) ?? code))) : t("候補の言語がこの Mac にありません。言語を指定して文字起こしすると、Apple Speech の言語データを取得できます。")}</small>}
  </div>;
}
