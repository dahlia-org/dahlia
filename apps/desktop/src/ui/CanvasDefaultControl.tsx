import { useState } from "react";
import { Info, LayoutDashboard } from "lucide-react";
import type { CanvasDefault, PanelSetup } from "../contract/media";
import { translate } from "./language";
import { requestSetting } from "./setting-route";

type Props = {setup:PanelSetup; changes:EventTarget; update:(canvas:CanvasDefault)=>void};

export function CanvasDefaultControl({setup,changes,update}:Props) {
  const [review,setReview]=useState<PanelSetup>();
  const {liveCanvas,canvasDestination}=setup;
  if (review===setup && canvasDestination) return <div className="canvas-confirm" role="group" aria-label={translate("ライブ Canvas の確認")}>
    {translate("次回からライブ初版を保存し、確定発話・撮影画像・Canvas を {0} に自動送信します。",`${canvasDestination.provider} / ${canvasDestination.model}`)}
    <button type="button" onClick={()=>{setReview(undefined);update({enabled:true,confirmed:canvasDestination});}}>{translate("次回から有効にする")}</button>
    <button type="button" onClick={()=>setReview(undefined)}>{translate("キャンセル")}</button>
  </div>;
  return <div className="canvas-switch">
    <label><LayoutDashboard/>{translate("Canvas の更新")}
      <input type="checkbox" role="switch" name="defaultCanvas" checked={liveCanvas} disabled={!canvasDestination && !liveCanvas}
        onChange={()=>liveCanvas ? update({enabled:false}) : setReview(setup)}/>
    </label>
    {!canvasDestination && <button type="button" className="canvas-help" aria-label={translate("画像認識モデルを設定")} onClick={()=>void requestSetting(changes,{page:"vision",focus:"summary.imageModel"})}>
      <Info/>
    </button>}
  </div>;
}
