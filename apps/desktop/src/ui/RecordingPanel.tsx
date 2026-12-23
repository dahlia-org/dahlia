import { requestError, translate, useDisplayLanguage } from "./language";
import { useEffect, useState } from "react";
import { ArrowUpRight, Camera, Square } from "lucide-react";
import type { PanelClient } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { CaptureTarget } from "./CaptureTarget";
import { LiveInputs } from "./LiveInputs";
import { CaptionControls } from "./CaptionControls";
import { Captions } from "./LiveTranscript";
import { LiveCanvasControl } from "./LiveCanvasControl";
import { ErrorBanner } from "./WindowErrors";
import { RecordingSetupPanel } from "./RecordingSetupPanel";
import { RecordingRecovery } from "./RecordingRecovery";
import { elapsed, phases } from "./time";

type PanelJob = Awaited<ReturnType<PanelClient["active"]>>;
type Action = (task:Promise<void>) => Promise<void>;

function useActiveRecording(api: PanelClient) {
  const [job,setJob] = useState<PanelJob>();
  const [disconnected,setDisconnected] = useState(false);
  useEffect(()=>{
    let closed=false;
    let timer:ReturnType<typeof setTimeout>;
    async function poll() {
      try {
        const current=await api.active({});
        if (!closed) { setJob(current); setDisconnected(false); }
      } catch { if (!closed) setDisconnected(true); }
      if (!closed) timer=setTimeout(poll,500);
    }
    void poll();
    return ()=>{ closed=true; clearTimeout(timer); };
  },[api]);
  return {job,disconnected};
}

function PanelHeader({api, job, perform}: {api: PanelClient; job?: PanelJob; perform: Action}) {
  const active = job?.phase === "recording";
  return <div className="toolbar electrobun-webkit-app-region-drag">
    <b role="status" className={active ? "on-air" : undefined}>{job ? translate(phases[job.phase]) : job === null ? translate("録音待機中") : translate("接続中…")}</b>
    {active && job.started !== undefined && <time>{elapsed(Date.now() - job.started)}</time>}
    {job && <button className="icon electrobun-webkit-app-region-no-drag" aria-label={translate("会議を表示")} onClick={() => perform(api.showMeeting({}))}><ArrowUpRight/></button>}
    {active && <button className="record stop electrobun-webkit-app-region-no-drag" aria-label={translate("録音を停止")}
      onClick={() => perform(api.stop({recording: job.recording}))}><Square fill="currentColor"/>{translate("停止")}</button>}
    {job?.phase === "transcribing" && <button className="electrobun-webkit-app-region-no-drag" onClick={() => perform(api.cancel({recording: job.recording}))}>{translate("中止")}</button>}
  </div>;
}

function RecordingTools({api, job, perform, disconnected}: {api: PanelClient; job: RecordingJob; perform: Action; disconnected:boolean}) {
  const [shooting, setShooting] = useState(false);
  const [visible, show] = useState(true);
  const {recording, live, captionLocale} = job;
  function photograph() {
    setShooting(true);
    void perform(api.photograph({recording})).finally(() => setShooting(false));
  }
  return <>
    <div className="panel-sources">
      <LiveInputs api={api} job={job} act={perform} disabled={disconnected}/>
      <CaptionControls api={api} job={job} act={perform} panel={{visible,toggle:()=>show(!visible),disconnected}}/>
    </div>
    <div className="panel-tools">
      <button disabled={shooting} onClick={photograph} aria-description={job.analyzeCaptures ? translate("撮影画像を AI に送信") : undefined}>
        <Camera/>{translate("撮影…")}{job.analyzeCaptures && <small>AI</small>}</button>
      <CaptureTarget job={job} api={api} act={perform} inline/>
      <LiveCanvasControl job={job} api={api} act={perform}/>
    </div>
    {live && visible && <Captions key={captionLocale} api={api} recording={recording} source={live}/>}
  </>;
}

type Props = {api:PanelClient; changes:EventTarget};

function PanelContent({api, changes, job, disconnected}: Props & {job?: PanelJob; disconnected: boolean}) {
  const [error, setError] = useState("");
  async function perform(task: Promise<void>) {
    try { await task; } catch (reason) { setError(requestError(reason)); }
  }
  return <div className="recording-panel">
    <PanelHeader api={api} job={job} perform={perform}/>
    {job && <RecordingRecovery api={api} job={job} act={perform} disabled={disconnected}/>}
    <div className="panel-body">
      {disconnected && <p role="alert">{translate("録音状態を取得できません。")}</p>}
      {error && <ErrorBanner message={error} close={() => setError("")}/>}
      {job?.errors.map(warning => <ErrorBanner key={warning.id} message={warning.message}
        close={() => perform(api.dismissMeetingError({id: job.meeting, errorId: warning.id}))}/>)}
      {job?.phase === "recording" && <RecordingTools key={job.recording} api={api} job={job} perform={perform} disconnected={disconnected}/>}
      {job === null && <RecordingSetupPanel api={api} changes={changes} disconnected={disconnected} perform={perform}/>}
    </div>
  </div>;
}

export function RecordingPanel({api,changes}: Props) {
  useDisplayLanguage();
  const {job,disconnected} = useActiveRecording(api);
  return <PanelContent key={job?.recording} api={api} changes={changes} job={job} disconnected={disconnected}/>;
}
