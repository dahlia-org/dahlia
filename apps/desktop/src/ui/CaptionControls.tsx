import { Eye, EyeOff } from "lucide-react";
import type { PanelClient } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { CaptionOverlayControl } from "./CaptionOverlayControl";
import { RecordingCaptionFields } from "./RecordingCaptionFields";
import { translate } from "./language";

type Props = {
  api:Pick<PanelClient,"changeCaptions" | "setCaptionOverlay">;
  job:RecordingJob;
  act:(task:Promise<void>)=>void;
  panel?:{visible:boolean; toggle:()=>void; disconnected:boolean};
};

export function CaptionControls({api,job,act,panel}:Props) {
  const {recording,captionControl,captionLocale,live}=job;
  if (job.phase!=="recording") return null;
  const toggleLabel=translate(panel?.visible ? "このパネルの字幕を隠す" : "このパネルに字幕を表示");
  function change(locale:string|null, resumeOnly=false) {
    if (captionControl && !captionControl.pending) act(api.changeCaptions({recording,expected:captionControl.revision,locale,resumeOnly}));
  }
  return <div className="caption-controls">
    <RecordingCaptionFields enabled={!!captionLocale} locale={captionLocale ?? (panel ? "off" : job.resumeCaptionLocale ?? "off")} locales={captionControl?.locales}
      panel={!!panel} disabled={panel?.disconnected} pending={captionControl?.pending}
      toggle={captionControl && job.resumeCaptionLocale ? ()=>change(captionLocale ? null : job.resumeCaptionLocale!) : undefined}
      change={value=>change(value==="off" ? null : value, !panel && !captionLocale)}/>
    {panel && live && <button type="button" className="panel-caption-toggle" aria-expanded={panel.visible}
      aria-label={toggleLabel} onClick={panel.toggle}>{panel.visible ? <Eye/> : <EyeOff/>}</button>}
    {panel && <CaptionOverlayControl api={api} job={job} act={act} compact/>}
  </div>;
}
