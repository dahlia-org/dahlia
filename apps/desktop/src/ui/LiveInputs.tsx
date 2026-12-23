import type { Client } from "../contract/api";
import type { InputSelection, MicrophoneRequests, RecordingJob } from "../contract/media";
import { RecordingSourceFields } from "./RecordingSourceFields";

type Props = {
  api:Pick<Client,"inputLevels" | keyof MicrophoneRequests | "changeInput">;
  job:RecordingJob;
  act:(task:Promise<void>)=>void;
  disabled?:boolean;
};

export function LiveInputFields({api,job,act,disabled,open}:Props & {open:boolean}) {
  const {source,recording,inputs}=job;
  const busy=!!inputs?.pending || !!job.recovery?.pending;
  function change(selection:InputSelection) {
    if (!inputs || busy || disabled) return;
    act(api.changeInput({recording,expected:inputs.revision,...selection}));
  }
  if (!inputs) return null;
  return <RecordingSourceFields api={api} source={source} microphone={inputs.microphone}
    busy={busy} disabled={disabled} open={open} change={change}/>;
}
