import { useState } from "react";
import { ChevronDown, ChevronUp, Square } from "lucide-react";
import type { Client } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { Timer } from "./ActiveJobs";
import { CaptionControls } from "./CaptionControls";
import { CaptureTarget } from "./CaptureTarget";
import { InputLevels } from "./InputLevels";
import { LiveCanvasControl } from "./LiveCanvasControl";
import { LiveInputFields } from "./LiveInputs";
import { RecordingRecovery } from "./RecordingRecovery";
import { translate } from "./language";
import { phases } from "./time";

type Props = {
  api:Client; job:RecordingJob; title?:string; visit:()=>void; floating?:boolean;
  act:(task:Promise<void>)=>void;
};

export function RecordingDock({api,job,title,visit,floating,act}:Props) {
  const [expanded,setExpanded]=useState(!floating);
  const {phase,recording,started,source}=job;
  const live=phase==="recording";
  const status=translate(phases[phase]);
  return <div className="audio-dock" data-floating={!!floating}>
    <section className="recording-dock" aria-label={status}>
      <div className="dock-heading">
        <button className="dock-meeting" onClick={visit} aria-label={translate("{0}の会議へ",status)}>
          <span className="dock-status">
            <span role="status">{status}</span>
            {live && started!==undefined && <Timer started={started}/>}
          </span>
          <span className="truncate">{title || translate("会議を開く")}</span>
        </button>
        {live && <>
          <button id="action" className="record stop" onClick={()=>act(api.stop({recording}))}>
            <Square fill="currentColor"/>{translate("停止")}
          </button>
          <button className="dock-expand" aria-expanded={expanded} onClick={()=>setExpanded(!expanded)}
            aria-label={translate(expanded ? "録音操作を畳む" : "録音操作を表示")}>
            {expanded ? <ChevronDown/> : <ChevronUp/>}
          </button>
        </>}
      </div>
      <RecordingRecovery api={api} job={job} act={act}/>
      {live && <InputLevels api={api} recording={recording} source={source}/>}
      {live && expanded && <div className="dock-controls input-picker" aria-busy={!!job.inputs?.pending || !!job.recovery?.pending}>
        <LiveInputFields api={api} job={job} act={act} open/>
        <CaptureTarget api={api} job={job} act={act}/>
        <CaptionControls api={api} job={job} act={act}/>
        <LiveCanvasControl api={api} job={job} act={act} sidebar/>
      </div>}
    </section>
  </div>;
}
