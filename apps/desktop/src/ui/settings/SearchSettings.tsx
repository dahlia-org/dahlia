import { RotateCcw } from "@lucide/solid";
import { createEffect, createSignal, Show } from "solid-js";
import type { RequestClient } from "../../contract/request";
import type { RankingRequests } from "../../contract/search-benchmark";
import type { DictionaryRequests } from "../../contract/search-dictionary";
import { defaultWeights, searchFields, type SearchPreferences, type SearchWeights } from "../../contract/search";
import { createTranslator } from "../language";
import { searchFields as fields } from "../search-fields";
import { RankingBenchmark } from "./RankingBenchmark";
import { SearchDictionaries } from "./SearchDictionaries";
import "./search.css";

type Props={
  api:RequestClient<RankingRequests & DictionaryRequests>;
  settings:SearchPreferences;saved:SearchPreferences;disabled:boolean;
  update:(patch:Partial<SearchPreferences>)=>void;
};

export function SearchSettings(props:Props) {
  const t=createTranslator();
  const [undo,remember]=createSignal<{previous:SearchPreferences;recommended:SearchWeights}>();
  const matches=(value:SearchPreferences)=>value.customRanking && searchFields.every(field=>value.searchWeights[field]===undo()?.recommended[field]);
  const selected=()=>!!undo() && matches(props.settings);
  createEffect(selected,valid=>{if (!valid) remember(undefined);});
  const custom=()=>props.settings.customRanking;
  const weights=()=>custom() ? props.settings.searchWeights : defaultWeights;
  function edit(patch:Partial<SearchPreferences>) {
    remember(undefined);
    props.update(patch);
  }
  function apply(recommended:SearchWeights) {
    const {customRanking,searchWeights}=props.settings;
    remember({previous:{customRanking,searchWeights},recommended});
    props.update({customRanking:true,searchWeights:recommended});
  }
  return <>
    <SearchDictionaries api={props.api} disabled={props.disabled}/>
    <fieldset class="details search-settings" disabled={props.disabled}>
      <legend>{t("検索結果の優先順位")}</legend>
      <div class="ranking-toolbar">
        <div class="ranking-options" data-setting="search.ranking" role="group" aria-label={t("優先順位")}>
          <button type="button" aria-pressed={custom() ? "false" : "true"} onClick={()=>edit({customRanking:false})}>{t("標準")}</button>
          <button type="button" aria-pressed={custom() ? "true" : "false"} onClick={()=>edit({customRanking:true})}>{t("カスタム")}</button>
        </div>
        <Show when={custom()}><button class="reset-ranking" type="button" onClick={()=>edit({searchWeights:{...defaultWeights}})}>
          <RotateCcw aria-hidden="true"/>{t("標準の値に戻す")}
        </button></Show>
      </div>
      <small>{t("数値が大きい項目ほど上位に表示します。0 にすると検索対象から外れます。")}</small>
      <div class="ranking-fields">
        {searchFields.map(field=><label>
          <span>{t(fields[field].label)}</span>
          <input type="range" min={0} max={10} step={1} name={field} disabled={!custom()} value={weights()[field]}
            aria-label={t(fields[field].label)} onInput={event=>edit({searchWeights:{...weights(),[field]:event.currentTarget.valueAsNumber}})}/>
          <output>{String(weights()[field])}</output>
        </label>)}
      </div>
      <Show when={!Object.values(weights()).some(Boolean)}><small role="status">{t("すべて 0 の場合は標準の値で保存します。")}</small></Show>
      <Show when={selected() && undo()}>{change=><div class="ranking-undo" aria-live="polite">
        <span>{t(matches(props.saved) ? "推奨値を適用しました。" : "未保存の変更")}</span>
        <button type="button" onClick={()=>edit(change().previous)}>{t("元に戻す")}</button>
      </div>}</Show>
      <RankingBenchmark api={props.api} weights={weights()} apply={apply}/>
      <small>{t("この設定はアプリ内の検索にのみ適用されます。Local MCP の検索は標準のままです。")}</small>
    </fieldset>
  </>;
}
