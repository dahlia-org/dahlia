import { translate } from "./language";
import { useClock } from "./useClock";
import { AudioLines } from "lucide-react";
import type { Client, State } from "../contract/api";
import type { RecordingJob } from "../contract/media";
import { elapsed, phases } from "./time";

type Actions = {api: Client; act: (request: Promise<void>, meeting?: string) => void};
type JobProps = Actions & {state: State; navigate: (id: string) => void};

export function Timer({started}: {started: number}) {
  const now = useClock("second");
  return <time>{elapsed(now - started)}</time>;
}

export function RecordingActions({api, act, job}: Actions & {job: RecordingJob}) {
  const {phase, recording} = job;
  if (phase === "transcribing") {
    return <button onClick={() => act(api.cancel({recording}))}>{translate("文字起こしを中止")}</button>;
  }
  return null;
}

export function ActiveJobs({viewing, ...props}: JobProps & {viewing: boolean}) {
  const {api, act, state, navigate} = props;
  const {job, playback} = state;
  return <>
    {playback && <div className="active-job">
      <button className="return" onClick={() => navigate(playback.id)}>{translate("再生中の会議へ")}</button>
      <Timer started={playback.started - playback.offset}/>
      <button onClick={() => act(api.stopPlayback({}), playback.id)}>{translate("再生を停止")}</button>
    </div>}
    {job?.phase === "transcribing" && (!viewing || job.meeting !== state.meeting?.id) && <div className="active-job">
      <button className="return" onClick={() => navigate(job.meeting)}>
        <AudioLines/><span className="truncate">{state.titles[job.meeting] ?? translate("会議を開く")}</span>
        {translate("{0}の会議へ", translate(phases[job.phase]))}
      </button>
      <RecordingActions api={api} act={request => act(request, job.meeting)} job={job}/>
    </div>}
  </>;
}
