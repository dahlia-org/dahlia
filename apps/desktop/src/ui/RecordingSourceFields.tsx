import { Mic, Monitor, RefreshCw } from "lucide-react";
import type { InputSelection, MicrophoneRequests, RecordingJob } from "../contract/media";
import type { RequestClient } from "../contract/request";
import { MicrophoneOptions, useMicrophones } from "./MicrophoneOptions";
import { MicrophoneVolume } from "./MicrophoneVolume";
import { translate } from "./language";

type Props = {
  api:RequestClient<MicrophoneRequests>; source:RecordingJob["source"]; microphone:string;
  busy?:boolean; disabled?:boolean; open:boolean;
  change:(selection:InputSelection)=>void;
};

export function RecordingSourceFields({api,source,microphone,busy,disabled,open,change}:Props) {
  const {devices,failed,refresh}=useMicrophones(api,open);
  const mic=source!=="system", system=source!=="mic";
  return <>
    <div className="microphone-field"><label><Mic/>{translate("マイク")}
      <select name="liveMicrophone" value={mic ? `device:${microphone}` : "off"} disabled={busy || disabled}
        onChange={({target})=>change(target.value==="off" ? {source:"mic",enabled:false} :
          {source:"mic",enabled:true,microphone:target.value.slice("device:".length)})}>
        <option value="off" disabled={!system}>{translate("オフ")}</option>
        <MicrophoneOptions devices={devices} selected={mic ? microphone : ""} prefix="device:"/>
      </select>
    </label>
      {mic && <MicrophoneVolume api={api} devices={devices} selected={microphone} refresh={refresh} disabled={busy || disabled}/>}
    </div>
    <label><Monitor/>{translate("Mac の音声")}
      <input name="liveSystem" type="checkbox" role="switch" checked={system} disabled={busy || disabled || !mic}
        onChange={event=>change({source:"system",enabled:event.target.checked})}/>
    </label>
    {failed && <p role="alert">{translate("入力機器一覧を取得できませんでした。")}</p>}
  </>;
}
