import { useState } from "react";
import { CircleAlert, Clock3, ScanText, Sparkles, X } from "lucide-react";
import type { Client } from "../../contract/api";
import type { ImageProgress, Shot } from "../../contract/media";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";

type Props={api:Pick<Client,"controlImageJob"|"removeImageAnalysis">;id:string;shot:Shot;expanded:boolean};

function stageLabel({stage,status,attempts}:ImageProgress) {
  const device=stage==="device";
  switch (status) {
    case "waiting": return translate("画像認識モデルに接続できません");
    case "interrupted": return translate("AI 解析を中断しました");
    case "failed": return translate(device ? "Mac で文字を認識できませんでした" : "AI で解析できませんでした");
    case "running": return translate(device ? "Mac で文字を認識中" : "AI で画像を解析中");
    case "queued": return attempts ? translate("自動再試行待ち · {0}/5",attempts+1) : translate(device ? "Mac での認識待ち" : "AI 解析待ち");
  }
}

export function ImageStatus({api,id,shot,expanded}:Props) {
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const {processing,analysis}=shot;
  const target={id,shot:shot.id,version:shot.version};
  async function perform(request:Promise<void>) {
    setBusy(true); setError("");
    try { await request; } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  if (processing) {
    const {stage,status,token,automatic}=processing;
    const retry=["waiting","interrupted","failed"].includes(status);
    const Icon=retry ? CircleAlert : status==="queued" ? Clock3 : stage==="device" ? ScanText : Sparkles;
    const control=(action:"stop"|"retry")=>perform(api.controlImageJob({...target,action,token}));
    return <div className="image-status" data-attention={retry || undefined}>
      <span role="status"><Icon/>{stageLabel(processing)}
        {automatic && stage==="device" && !retry && <small>{translate("この後 AI に送信")}</small>}
      </span>
      {retry && (automatic ? <ConfirmButton label={translate("再試行")} disabled={busy} accept={()=>control("retry")}
        message={translate("画像を再送して解析しますか？ 設定した画像認識モデルと代替モデルのみを使用します。")}/> :
        <button type="button" disabled={busy} onClick={()=>control("retry")}>{translate("再試行")}</button>)}
      <button type="button" disabled={busy} aria-label={translate("この画像の処理を中止")}
        onClick={()=>control("stop")}><X/></button>
      {error && <p role="alert">{error}</p>}
    </div>;
  }
  if (!analysis) return null;
  return <div className="image-status" data-complete>
    <span aria-description={`${analysis.provider} / ${analysis.model}`}><Sparkles/>{translate(analysis.caption ? "AI の説明と文字" : "AI の認識結果")}
      {expanded && <small>{analysis.provider} / {analysis.model}</small>}
    </span>
    {expanded && <ConfirmButton label={translate("AI の結果を削除")} disabled={busy} accept={()=>perform(api.removeImageAnalysis(target))}
      message={translate("AI が追加した説明と文字を削除します。手動で編集した説明と Mac で認識した文字は残ります。")}/>}
    {error && <p role="alert">{error}</p>}
  </div>;
}
