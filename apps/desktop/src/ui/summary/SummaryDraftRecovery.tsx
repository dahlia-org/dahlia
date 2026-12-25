import { useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";
import { useCopyFeedback } from "../useCopyFeedback";

export function summaryDraftBody(raw:string) {
  try {
    const value:unknown=JSON.parse(raw);
    if (value && typeof value==="object" && "body" in value && typeof value.body==="string") return value.body;
  } catch {}
  return raw;
}

export function SummaryDraftRecovery({api,id}:{api:Pick<Client,"copySummary">;id:string}) {
  const key=`document:${id}:summary`;
  const [draft,setDraft]=useState<{raw:string;body:string}>();
  const [error,setError]=useState("");
  const {status,feedback,copy}=useCopyFeedback(()=>api.copySummary({markdown:draft!.body}));
  useEffect(()=>{
    try {
      const raw=localStorage.getItem(key);
      if (raw!==null) setDraft({raw,body:summaryDraftBody(raw)});
    } catch (reason) { setError(requestError(reason)); }
  },[key]);
  function discard() {
    try {
      if (localStorage.getItem(key)!==draft!.raw) throw new Error("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。");
      localStorage.removeItem(key);
      setDraft(undefined); setError("");
    } catch (reason) { setError(requestError(reason)); }
  }
  return <>
    {draft && <details className="summary-draft">
      <summary>{translate("未保存の編集")}</summary>
      <p>{translate("以前の要約の下書きです。内容をコピーしてから破棄できます。")}</p>
      <textarea readOnly aria-label={translate("未保存の編集")} value={draft.body}/>
      <div className="actions">
        <button type="button" disabled={status==="writing"} onClick={copy}>{translate("Markdown をコピー")}</button>
        <span role="status">{feedback}</span>
        <ConfirmButton label={translate("下書きを破棄")} disabled={status==="writing"} accept={discard}
          message={translate("この編集を完全に破棄しますか？ 元の会議は変更されません。この操作は取り消せません。")}/>
      </div>
    </details>}
    {error && <p role="alert">{error}</p>}
  </>;
}
