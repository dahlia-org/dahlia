import { translate } from "./language";
import { useState } from "react";
import { Info, LayoutDashboard } from "lucide-react";
import type { Client } from "../contract/api";
import type { RecordingJob } from "../contract/media";

export function LiveCanvasControl({job,api,act}:{job:RecordingJob;api:Pick<Client,"liveCanvas">;act:(task:Promise<void>)=>void}) {
  const [confirm,ask]=useState(false);
  const [showReason,setShowReason]=useState(false);
  const {recording,canvasThread,liveDraft}=job;
  if (job.phase!=="recording") return null;
  function toggle(enabled:boolean) {
    ask(false);
    act(api.liveCanvas({recording,enabled}));
  }
  if (confirm && !canvasThread) return <div className="canvas-confirm" role="group" aria-label={translate("ライブ Canvas の確認")}>
    {translate("録音開始からの確定発話、今後の撮影画像、現在の Canvas を画像認識モデルに送信します。")}
    <button onClick={()=>toggle(true)}>{translate("送信を開始")}</button><button onClick={()=>ask(false)}>{translate("キャンセル")}</button>
  </div>;
  return <div className="canvas-switch">
    <label><LayoutDashboard/>{translate("Canvas の更新")}
      <input type="checkbox" role="switch" name="liveCanvas" checked={!!canvasThread} disabled={!canvasThread && !liveDraft}
        onChange={()=>canvasThread ? toggle(false) : ask(true)}/>
    </label>
    {!liveDraft && !canvasThread && <>
      <button className="canvas-help" aria-label={translate("Canvas を更新できない理由")} aria-expanded={showReason}
        onClick={()=>setShowReason(!showReason)}><Info/></button>
      {showReason && <small>{translate("次の録音前に初版の保存を有効にしてください")}</small>}
    </>}
  </div>;
}
