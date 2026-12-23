import { PictureInPicture2, X } from "lucide-react";
import type { PanelClient } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { translate } from "./language";

type Props = {api:Pick<PanelClient,"setCaptionOverlay">; job:RecordingJob; act:(task:Promise<void>)=>void; compact?:boolean};

export function CaptionOverlayControl({api,job,act,compact}:Props) {
  const {recording,captionOverlay} = job;
  if (job.phase!=="recording" || !job.live) return null;
  const label = translate(captionOverlay ? "字幕ウィンドウを閉じる" : "字幕を別ウィンドウで表示");
  const pending = captionOverlay && !captionOverlay.ready;
  const toggle = () => act(api.setCaptionOverlay(captionOverlay
    ? {recording,action:"hide",overlay:captionOverlay.id} : {recording,action:"show"}));
  return <button className="caption-overlay" aria-pressed={!!captionOverlay} aria-label={label} aria-busy={!!pending}
    aria-description={captionOverlay ? label : translate("字幕を最前面に表示します。画面共有や主画面の撮影に映る場合があります。")}
    onClick={toggle}>
    {captionOverlay ? <X/> : <PictureInPicture2/>}
    {!compact && translate(pending ? "字幕を準備中…" : captionOverlay ? "字幕窓を閉じる" : "字幕を別窓に")}
  </button>;
}
