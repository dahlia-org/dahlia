import { Mic, Monitor, RefreshCw, X } from "lucide-react";
import type { InputSelection, MicrophoneRequests, RecordingJob } from "../contract/media";
import type { RequestClient } from "../contract/request";
import { MicrophoneOptions, useMicrophones } from "./MicrophoneOptions";
import { MicrophoneVolume } from "./MicrophoneVolume";
import { translate } from "./language";

type Props = {
  api:RequestClient<MicrophoneRequests>; source:RecordingJob["source"]; microphone:string;
  active?:boolean; busy?:boolean; disabled?:boolean; id?:string; open:boolean;
  change:(selection:InputSelection)=>void;
};

export function RecordingSourceFields({api,source,microphone,active,busy,disabled,id,open,change}:Props) {
  const {devices,failed,refresh}=useMicrophones(api,open);
  const mic=source!=="system", system=source!=="mic";
  return <>
    {id && <div className="input-picker-title">
      <strong>{translate("録音元")}</strong>
      <small role="status">{busy && translate("切り替え中…")}</small>
      <button type="button" aria-label={translate("一覧を更新")} onClick={refresh}><RefreshCw/></button>
      <button type="button" popoverTarget={id} popoverTargetAction="hide" aria-label={translate("閉じる")}><X/></button>
    </div>}
    <div className="microphone-field"><label><Mic/>{translate("マイク")}
      <select name={active ? "liveMicrophone" : "defaultMicrophone"} value={mic ? `device:${microphone}` : "off"} disabled={busy || disabled}
        onChange={({target})=>change(target.value==="off" ? {source:"mic",enabled:false} :
          {source:"mic",enabled:true,microphone:target.value.slice("device:".length)})}>
        <option value="off" disabled={!system}>{translate("オフ")}</option>
        <MicrophoneOptions devices={devices} selected={mic ? microphone : ""} prefix="device:"/>
      </select>
    </label>
      {mic && <MicrophoneVolume api={api} devices={devices} selected={microphone} refresh={refresh} disabled={busy || disabled}/>}
    </div>
    <label><Monitor/>{translate("Mac の音声")}
      <input name={active ? "liveSystem" : "defaultSystem"} type="checkbox" role="switch" checked={system} disabled={busy || disabled || !mic}
        onChange={event=>change({source:"system",enabled:event.target.checked})}/>
    </label>
    {failed && <p role="alert">{translate("入力機器一覧を取得できませんでした。")}</p>}
  </>;
}
