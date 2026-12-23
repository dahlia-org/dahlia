import { requestError, translate } from "../language";
import { useState } from "react";
import type { Client } from "../../contract/api";
import type { ReferencePreview } from "../../contract/assistant";
import { googleDriveService } from "../../contract/gateway";
import { ServicePicker } from "../ExternalTools";
import { useExternalService } from "../useExternalService";

type Props = {api:Client;id:string;summary:string;original:ReferencePreview;disabled:boolean;
  openChat:(thread:string)=>void;configureChat?:()=>void;cancel:()=>void};

export function ShareSummary({api,id,summary,original,disabled,openChat,configureChat,cancel}:Props) {
  const services=useExternalService(api,true,googleDriveService);
  const external=services.value;
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  async function send() {
    if (!external || disabled || busy) return;
    setError(""); setBusy(true);
    try { openChat(await api.shareSummary({id,summary,transcript:original.digest,external})); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <fieldset className="details summary-share" disabled={busy}>
      <legend>{translate("Google ドキュメントに書き出す")}</legend>
      <p>{translate("「{0}」の会議名・日時・保存済み要約・確定文字起こし全文をチャットモデルに送ります。Google Drive の MCP を選び、外部への送信内容はチャットで毎回確認してください。", original.title)}</p>
      <details><summary>{translate("文字起こしを確認")}</summary><pre className="reference-preview">{original.body}</pre></details>
      <ServicePicker picker={services} disabled={disabled || busy}/>
      <div className="actions"><button onClick={cancel}>{translate("キャンセル")}</button>
        {configureChat ? <button onClick={configureChat}>{translate("チャットモデルを設定")}</button>
          : <button disabled={disabled || !external || busy} onClick={send}>{translate("新しいチャットで依頼")}</button>}</div>
      {error && <p role="alert">{error}</p>}
  </fieldset>;
}
