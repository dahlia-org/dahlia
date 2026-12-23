import { AudioLines, MicOff, RotateCcw, VolumeX } from "lucide-react";
import type { Client } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { translate } from "./language";

type Props = {
  api: Pick<Client,"resumeInput">;
  job: RecordingJob;
  act: (task:Promise<void>)=>void;
  disabled?: boolean;
};

export function RecordingRecovery({api,job,act,disabled}:Props) {
  if (job.phase!=="recording") return null;
  const {recording,recovery}=job;
  if (!recovery) return job.inputGap && job.source==="both" ? <div className="input-restored" role="status">
    <AudioLines/>{translate("両方を録音中 · 中断した区間があります")}
  </div> : null;
  const mic=recovery.source==="mic";
  return <div className="input-recovery">
    <span role="status">{mic ? <MicOff/> : <VolumeX/>}
      {translate(mic ? "Mac の音声のみ録音中" : "マイクのみ録音中")}
    </span>
    <button disabled={disabled || recovery.pending || !!job.inputs?.pending} onClick={()=>act(api.resumeInput({recording,interruption:recovery.id}))}>
      <RotateCcw/>{translate(recovery.pending ? "再開中…" : mic ? "マイクを再開" : "Mac の音声を再開")}
    </button>
  </div>;
}
