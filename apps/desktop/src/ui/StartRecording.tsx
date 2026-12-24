import { Mic } from "lucide-react";
import { translate } from "./language";

export function StartRecording({start,disabled}:{start:()=>void;disabled:boolean}) {
  const label=translate("この会議に録音");
  return <button id="action" className="record electrobun-webkit-app-region-no-drag" aria-label={label} aria-keyshortcuts="Meta+Shift+R"
    disabled={disabled} onClick={start}><Mic/>{label}</button>;
}
