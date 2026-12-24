import { AudioLines, Mic, Square } from "lucide-react";
import type { RecordingJob } from "../contract/media";
import { translate } from "./language";
import { phases } from "./time";

type Props = {meeting:string; job?:RecordingJob; disabled:boolean; start:()=>void; stop:(recording:string)=>void; open:(meeting:string)=>void};

export function StartRecording({meeting,job,disabled,start,stop,open}:Props) {
  if (job?.phase === "transcribing") return null;
  if (job && job.meeting !== meeting) {
    return <button className="record-elsewhere electrobun-webkit-app-region-no-drag" onClick={()=>open(job.meeting)}>
      <AudioLines/>{translate(job.phase === "recording" ? "別のミーティングで録音中" : "録音先のミーティングを開く")}</button>;
  }
  if (job) {
    return <button className="record stop electrobun-webkit-app-region-no-drag" disabled={job.phase !== "recording"}
      onClick={()=>stop(job.recording)}><Square fill="currentColor"/>{translate(job.phase === "recording" ? "録音を停止" : phases[job.phase])}</button>;
  }
  const label=translate("録音を開始");
  return <button id="action" className="record electrobun-webkit-app-region-no-drag" aria-label={label} aria-keyshortcuts="Meta+Shift+R"
    disabled={disabled} onClick={start}><Mic/>{label}</button>;
}
