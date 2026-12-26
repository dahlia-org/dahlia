import { useEffect, useState } from "react";
import { Info } from "lucide-react";
import type { ChatClient } from "../contract/chat-window";
import type { AutoReviewConfig, Gateway } from "../contract/gateway";
import type { ModelOption } from "../contract/model-visibility";
import { EditorDialog } from "./EditorDialog";
import { requestError, translate } from "./language";
import { ModelField } from "./ModelField";
import "./auto-review.css";

type Props={
  api:Pick<ChatClient,"autoReviewConfig"|"saveAutoReview"|"models"|"gateways">;
  close:()=>void;
  saved?:(config:AutoReviewConfig)=>void;
};

export function AutoReviewDialog({api,close,saved}:Props) {
  const [previous,setPrevious]=useState<AutoReviewConfig>();
  const [draft,setDraft]=useState<AutoReviewConfig>();
  const [models,setModels]=useState<ModelOption[]>([]);
  const [accounts,setAccounts]=useState<Gateway[]>([]);
  const [error,fail]=useState("");
  const [revision,retry]=useState(0);
  useEffect(()=>{
    let active=true;
    fail("");
    setDraft(undefined);
    setModels([]);
    setAccounts([]);
    void Promise.allSettled([api.autoReviewConfig({}),api.models({piOnly:true}),api.gateways({})]).then(([config,items,hosts])=>{
      if (!active) return;
      if (config.status==="fulfilled") {
        setPrevious(config.value);
        setDraft(config.value);
      }
      if (items.status==="fulfilled") setModels(items.value);
      if (hosts.status==="fulfilled") setAccounts(hosts.value);
      const failure=[config,items,hosts].find(result=>result.status==="rejected");
      if (failure) fail(requestError(failure.reason));
    });
    return ()=>{active=false;};
  },[api,revision]);

  const dirty=!!previous && !!draft && (previous.reviewModel!==draft.reviewModel ||
    previous.reviewProvider!==draft.reviewProvider || previous.triageHost!==draft.triageHost);
  async function save() {
    if (!previous || !draft) return;
    await api.saveAutoReview({previous,value:draft});
    saved?.(draft);
    close();
  }
  return <EditorDialog title={translate("AI 審査の設定")} submit={translate("保存")} dirty={dirty} disabled={!dirty} close={close} save={save}>
    {error && <div role="alert">{error} <button type="button" disabled={dirty} onClick={()=>retry(n=>n+1)}>{translate("再試行")}</button></div>}
    {!draft ? !error && <p role="status">{translate("読み込み中…")}</p> :
      <div className="auto-review-config">
        <small>{translate("すべてのチャットに共通の設定です。この会話の承認方法は変わりません。")}</small>
        <div data-setting="agents.autoReviewModel">
          <ModelField label={translate("AI 審査モデル")} empty={translate("使わない（毎回手動で確認）")} choices={models}
            value={draft.reviewModel ? {provider:draft.reviewProvider,model:draft.reviewModel} : undefined}
            onChange={item=>setDraft({...draft,reviewProvider:item?.provider ?? "",reviewModel:item?.model ?? ""})}/>
          <small>{translate(draft.reviewModel ? "通常の AI 審査では、履歴と操作内容をこのモデルに追加送信します。利用できない場合は手動で確認します。"
            : "モデルを選ぶまで、AI 審査の会話でも操作を毎回手動で確認します。")}</small>
        </div>
        <div data-setting="agents.autoReviewTriage" className="review-triage">
          <label>{translate("OpenJev 事前審査")}
            <select value={draft.triageHost} disabled={!draft.triageHost && !accounts.length}
              onChange={event=>setDraft({...draft,triageHost:event.target.value})} aria-describedby="triage-scope">
              <option value="">{translate("オフ")}</option>
              {draft.triageHost && !accounts.some(item=>item.host===draft.triageHost) &&
                <option value={draft.triageHost} disabled>{draft.triageHost} · {translate("利用不可")}</option>}
              {accounts.map(({host})=><option key={host} value={host}>{host}</option>)}
            </select>
          </label>
          <small id="triage-scope">{translate(!draft.triageHost && !accounts.length ? "「AI アカウント」の詳細設定で Pi に Databricks を接続すると選択できます。" :
            "AI 審査モデルの選択が必要です。メッセージと予定操作を選んだ接続先に送り、日常的な操作では通常の審査を省略します。")}</small>
          <details><summary><Info size={14} aria-hidden/>{translate("送信内容と判定方法")}</summary>
            <small>{translate("OpenJev に送るのは、入力したメッセージ、作業フォルダの場所、予定操作です。確信度 0.85 未満や判定失敗時は通常の AI 審査に戻ります。操作を拒否した後は、その実行が終わるまで事前審査を使いません。")}</small>
          </details>
        </div>
      </div>}
  </EditorDialog>;
}
