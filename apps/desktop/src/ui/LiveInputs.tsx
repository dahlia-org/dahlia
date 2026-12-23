import { useId, useRef, useState } from "react";
import { LoaderCircle, SlidersHorizontal } from "lucide-react";
import type { PanelClient } from "../contract/api";
import type { InputSelection, MicrophoneRequests, RecordingJob } from "../contract/media";
import { InputLevels } from "./InputLevels";
import { RecordingSourceFields } from "./RecordingSourceFields";
import { translate } from "./language";

type Props = {
  api:Pick<PanelClient,"inputLevels" | keyof MicrophoneRequests | "changeInput">;
  job:RecordingJob;
  act:(task:Promise<void>)=>void;
  disabled?:boolean;
};

export function LiveInputs(props:Props) {
  const {api,job,disabled}=props;
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const [open,setOpen]=useState(false);
  const {source,recording,inputs}=job;
  const busy=!!inputs?.pending || !!job.recovery?.pending;
  const label=translate("録音元を変更");
  return <div className="live-inputs">
    <InputLevels api={api} recording={recording} source={source}/>
    {inputs && <>
      <button type="button" className="input-trigger" ref={trigger} popoverTarget={id} disabled={disabled}
        aria-label={label} aria-expanded={open} aria-busy={busy}>
        {busy ? <LoaderCircle aria-hidden/> : <SlidersHorizontal aria-hidden/>}
      </button>
      <div className="input-picker" id={id} popover="auto" role="group" aria-label={label}
        onToggle={event=>{
          const visible=event.newState==="open";
          setOpen(visible);
          if (!visible) return;
          const picker=event.currentTarget;
          const bounds=trigger.current!.getBoundingClientRect();
          picker.style.left=`${Math.max(10,Math.min(bounds.right,innerWidth-10)-picker.offsetWidth)}px`;
          picker.querySelector<HTMLSelectElement>("select:enabled")?.focus({preventScroll:true});
        }}>
        <LiveInputFields {...props} id={id} open={open}/>
      </div>
    </>}
  </div>;
}

export function LiveInputFields({api,job,act,disabled,id,open}:Props & {id?:string;open:boolean}) {
  const {source,recording,inputs}=job;
  const busy=!!inputs?.pending || !!job.recovery?.pending;
  function change(selection:InputSelection) {
    if (!inputs || busy || disabled) return;
    act(api.changeInput({recording,expected:inputs.revision,...selection}));
  }
  if (!inputs) return null;
  return <RecordingSourceFields api={api} active source={source} microphone={inputs.microphone}
    busy={busy} disabled={disabled} id={id} open={open} change={change}/>;
}
