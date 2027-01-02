import { ChartNoAxesColumnIncreasing, RefreshCw, X } from "@lucide/solid";
import type { RequestClient } from "../../contract/request";
import { searchFields, type SearchWeights } from "../../contract/search";
import type { RankingComparison, RankingRequests, RankingScore } from "../../contract/search-benchmark";
import { createLanguage, createTranslator } from "../language";
import { createEffect, createSignal, onCleanup, Show } from "solid-js";
import { searchFields as fields } from "../search-fields";
import { rankingControls, weightKey, type RankingState } from "./ranking-controls";

type Props = {api: RequestClient<RankingRequests>; weights: SearchWeights; apply: (weights: SearchWeights) => void};

const messages = {
  empty: "会議を保存すると、検索順位を評価できます。",
  insufficient: "検索例を作れませんでした。会議のタイトルやメモに言葉を追加してください。",
  stale: "対象の会議が変わりました。最新の会議で検索例を作り直してください。",
  cancelled: "評価を中止しました。",
  failed: "評価の処理に失敗しました。もう一度お試しください。",
} as const;

function ScoreRow(props: {label: string; score: RankingScore}) {
  return <tr><th scope="row">{props.label}</th>
    <td>{props.score.ndcg.toFixed(4)}</td><td>{props.score.mrr.toFixed(4)}</td>
  </tr>;
}

function RankingResult({comparison, apply}: {comparison: RankingComparison; apply: Props["apply"]}) {
  const translate=createTranslator();
  const {current, standard, recommended} = comparison;
  const changed = searchFields.filter(field => current.weights[field] !== recommended.weights[field]);
  const custom = searchFields.some(field => current.weights[field] !== standard.weights[field]);
  return <div class="ranking-result">
    <table aria-label={translate("検索順位の比較")}>
      <thead><tr><th scope="col">{translate("優先順位")}</th><th scope="col">NDCG@10</th><th scope="col">MRR</th></tr></thead>
      <tbody>
        <ScoreRow label={translate("選択中")} score={current}/>
        {custom && <ScoreRow label={translate("標準")} score={standard}/>}
        {!!changed.length && <ScoreRow label={translate("推奨値")} score={recommended}/>}
      </tbody>
    </table>
    {changed.length ? <>
      <ul>{changed.map(field => <li>{translate(fields[field].label)} <b>{current.weights[field]} → {recommended.weights[field]}</b></li>)}</ul>
      <button type="button" class="use-ranking" onClick={() => apply(recommended.weights)}>{translate("推奨値を使う")}</button>
    </> : <small>{translate("今回の検索例では、選択中の設定を上回る組み合わせはありませんでした。")}</small>}
    <details><summary>{translate("スコアの見方")}</summary>
      <small>{translate("上位10件を比べます。NDCG は関連する会議が上位に集まるほど、MRR は最初の関連会議が上にあるほど 1 に近づきます。検索例の元になった会議を最も関連の高い会議とみなします。")}</small>
    </details>
  </div>;
}

export function RankingBenchmark(props:Props) {
  const translate=createTranslator(),language=createLanguage();
  const [state,display]=createSignal<RankingState>({phase:"loading"});
  const controls=rankingControls(props.api,display);
  const {cancel,clear}=controls;
  createEffect(()=>true,()=>{void controls.load();});
  createEffect(()=>weightKey(props.weights),controls.reset);
  onCleanup(controls.dispose);
  const reuse=()=>!!state().sample && state().outcome?.status!=="stale";
  const measure=(again:boolean)=>controls.measure(again,props.weights);
  return <div class="ranking-benchmark">
    <h3><ChartNoAxesColumnIncreasing aria-hidden="true"/>{translate("検索順位を評価")}</h3>
    <small>{translate("最近の会議から検索例を作り、重みを比較します。この Mac 内だけで処理し、検索履歴は使いません。")}</small>
    <Show when={state().sample}>{sample=><small class="ranking-sample">{translate("{0} 件の会議 · 検索例 {1} 件 · {2} 作成", sample().meetings, sample().queries,
      new Date(sample().generatedAt).toLocaleString(language(), {dateStyle: "medium", timeStyle: "short"}))}</small>}</Show>
    <div class="actions">
      {state().phase === "running" ? <>
        <span aria-live="polite">{translate("検索順位を比較中…")}</span>
        <button type="button" onClick={cancel}><X aria-hidden="true"/>{translate("中止")}</button>
      </> : <>
        <button type="button" disabled={state().phase !== "idle"} onClick={() => measure(reuse())}>
          {translate(reuse() ? "同じ検索例で再測定" : state().sample ? "検索例を作り直す" : "検索例を作って評価")}
        </button>
        {reuse() && <button type="button" disabled={state().phase !== "idle"} onClick={() => measure(false)}>
          <RefreshCw aria-hidden="true"/>{translate("検索例を作り直す")}
        </button>}
        {state().sample && <button type="button" class="forget-ranking" disabled={state().phase !== "idle"} onClick={clear}>{translate("検索例を消去")}</button>}
      </>}
    </div>
    <div aria-live="polite" aria-atomic="true">
      <Show when={state().outcome} keyed>{outcome=>outcome.status==="ready"
        ? <RankingResult comparison={outcome.comparison} apply={props.apply}/>
        : <small>{translate(messages[outcome.status])}</small>}</Show>
    </div>
  </div>;
}
