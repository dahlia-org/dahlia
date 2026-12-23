import { Mic } from "lucide-react";
import { translate } from "./language";

export function StartRecording({start,disabled,compact,viewing}:{start:()=>void;disabled:boolean;compact:boolean;viewing:boolean}) {
  const label=translate(viewing ? "この会議に録音" : "クイック録音");
  return <button id="action" className="record electrobun-webkit-app-region-no-drag" aria-label={label} aria-keyshortcuts="Meta+Shift+R"
    disabled={disabled} onClick={start}><Mic/>{!compact && label}</button>;
}
