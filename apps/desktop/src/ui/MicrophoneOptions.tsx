import { useCallback, useEffect, useState } from "react";
import type { DeviceRequests } from "../contract/media";
import type { RequestClient } from "../contract/request";
import { translate } from "./language";
import { latestRequest } from "./workspace-changes";

type Devices = DeviceRequests["microphones"]["response"];

export function useMicrophones(api:RequestClient<Pick<DeviceRequests,"microphones">>, enabled=true) {
  const [devices,setDevices]=useState<Devices>();
  const [failed,setFailed]=useState(false);
  const [request]=useState(latestRequest);
  const refresh=useCallback(()=>{
    return request.run(()=>api.microphones({}),list=>{
      setDevices(list);
      setFailed(false);
    },()=>{ setDevices(undefined); setFailed(true); });
  },[api,request]);
  useEffect(()=>{
    if (!enabled) return;
    void refresh();
    window.addEventListener("focus",refresh);
    return ()=>{request.cancel();window.removeEventListener("focus",refresh);};
  },[enabled,refresh,request]);
  return {devices,failed,refresh};
}

export function MicrophoneOptions({devices,selected,prefix=""}:{devices?:Devices;selected:string;prefix?:string}) {
  return <>
    <option value={prefix}>{translate("システムのデフォルト")}</option>
    {selected && !devices?.some(device=>device.id===selected) &&
      <option disabled value={prefix+selected}>{translate(devices ? "指定した機器（未接続）" : "選択中のマイク")}</option>}
    {devices?.map(device=><option value={prefix+device.id} key={device.id}>{device.name}</option>)}
  </>;
}
