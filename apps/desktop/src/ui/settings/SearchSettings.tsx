import { RotateCcw } from "lucide-react";
import { useState } from "react";
import type { RequestClient } from "../../contract/request";
import type { RankingRequests } from "../../contract/search-benchmark";
import type { DictionaryRequests } from "../../contract/search-dictionary";
import { SearchDictionaries } from "./SearchDictionaries";
import { defaultWeights, searchFields, type SearchPreferences } from "../../contract/search";
import { translate } from "../language";
import { searchFields as fields } from "../search-fields";
import { RankingBenchmark } from "./RankingBenchmark";

type Props = {
  api: RequestClient<RankingRequests & DictionaryRequests>;
  settings: SearchPreferences;
  update: (patch: Partial<SearchPreferences>) => void;
  disabled: boolean;
};

export function SearchSettings(props: Props) {
  return <>
    <SearchDictionaries api={props.api} disabled={props.disabled}/>
    <RankingSettings {...props}/>
  </>;
}

function RankingSettings({api, settings, update, disabled}: Props) {
  const [undo, setUndo] = useState<SearchPreferences>();
  const {customRanking, searchWeights} = settings;
  const weights = customRanking ? searchWeights : defaultWeights;
  function edit(patch: Partial<SearchPreferences>) {
    setUndo(undefined);
    update(patch);
  }
  return <fieldset className="details search-settings" disabled={disabled}>
    <legend>{translate("検索結果の優先順位")}</legend>
    <div className="ranking-toolbar">
      <div className="ranking-options" data-setting="search.ranking" role="group" aria-label={translate("優先順位")}>
        <button type="button" aria-pressed={!customRanking} onClick={() => edit({customRanking: false})}>{translate("標準")}</button>
        <button type="button" aria-pressed={customRanking} onClick={() => edit({customRanking: true})}>{translate("カスタム")}</button>
      </div>
      {customRanking && <button className="reset-ranking" type="button" onClick={() => edit({searchWeights: {...defaultWeights}})}>
        <RotateCcw aria-hidden/>{translate("標準の値に戻す")}
      </button>}
    </div>
    <small>{translate("数値が大きい項目ほど上位に表示します。0 にすると検索対象から外れます。")}</small>
    <div className="ranking-fields">
      {searchFields.map(field => <label key={field}>
        <span>{translate(fields[field].label)}</span>
        <input type="range" min={0} max={10} step={1} name={field} disabled={!customRanking} value={weights[field]}
          aria-label={translate(fields[field].label)} onChange={event => edit({searchWeights: {...weights, [field]: event.target.valueAsNumber}})}/>
        <output>{weights[field]}</output>
      </label>)}
    </div>
    {!Object.values(weights).some(Boolean) && <small role="status">{translate("すべて 0 の場合は標準の値で保存します。")}</small>}
    {undo && <div className="ranking-undo" aria-live="polite">
      <span>{translate("推奨値を選択しました。保存すると検索に反映されます。")}</span>
      <button type="button" onClick={() => edit(undo)}>{translate("元に戻す")}</button>
    </div>}
    <RankingBenchmark api={api} weights={weights} apply={recommended => {
      setUndo({customRanking, searchWeights});
      update({customRanking: true, searchWeights: recommended});
    }}/>
    <small>{translate("この設定はアプリ内の検索にのみ適用されます。Local MCP の検索は標準のままです。")}</small>
  </fieldset>;
}
