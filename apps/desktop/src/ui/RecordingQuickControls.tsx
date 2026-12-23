import { useEffect, useRef, useState } from "react";
import { ChevronDown, ChevronUp, Mic } from "lucide-react";
import type { Client, State } from "../contract/api";
import { RecordingDock } from "./RecordingDock";
import { RecordingSetupFields } from "./RecordingSetupPanel";
import { requestError, translate } from "./language";

type Props = {api:Client; changes:EventTarget; state:State; select:(meeting:string)=>void; notify:(message:string)=>void; floating:boolean; start:React.ReactNode; setSaving:(saving:boolean)=>void};

export function StartRecording({start,disabled,compact,viewing}:{start:()=>void;disabled:boolean;compact:boolean;viewing:boolean}) {
  const label=translate(viewing ? "この会議に録音" : "クイック録音");
  return <button id="action" className="record electrobun-webkit-app-region-no-drag" aria-label={label} aria-keyshortcuts="Meta+Shift+R"
    disabled={disabled} onClick={start}><Mic/>{!compact && label}</button>;
}

export function RecordingQuickControls({api,changes,state,select,notify,floating,start,setSaving}:Props) {
  const dock=useRef<HTMLElement>(null);
  const [open,setOpen]=useState(false);
  useEffect(()=>{
    if (!open) return;
    function outside(event:PointerEvent) {
      if (!dock.current?.contains(event.target as Node)) setOpen(false);
    }
    function escape(event:KeyboardEvent) {
      if (event.key!=="Escape" || event.defaultPrevented || dock.current?.querySelector(":popover-open")) return;
      setOpen(false);
      dock.current?.querySelector<HTMLButtonElement>(".dock-expand")?.focus();
    }
    document.addEventListener("pointerdown",outside);
    document.addEventListener("keydown",escape);
    return ()=>{
      document.removeEventListener("pointerdown",outside);
      document.removeEventListener("keydown",escape);
    };
  },[open]);
  const {job}=state;
  const label=translate("音声と字幕");
  async function perform(task:Promise<void>) {
    try { await task; } catch (error) { notify(requestError(error)); }
  }
  if (job && job.phase!=="transcribing") return <RecordingDock api={api} job={job} act={perform} floating={floating}
    title={state.titles[job.meeting]} visit={()=>select(job.meeting)}/>;
  return <div className="audio-dock idle-dock">
    {start && <section ref={dock} className="recording-dock" aria-label={label}>
      <div className="dock-heading">
        {start}
        <button className="dock-expand" aria-label={label} aria-expanded={open} onClick={()=>setOpen(!open)}>
          {open ? <ChevronDown/> : <ChevronUp/>}
        </button>
      </div>
      {open && <RecordingSetupFields api={api} changes={changes} disconnected={false} perform={task=>{
        setSaving(true);
        return perform(task).finally(()=>setSaving(false));
      }}/>}
    </section>}
  </div>;
}
