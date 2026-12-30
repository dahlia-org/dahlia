import { useEffect, useState } from "react";
import type { Harness, PiLaunchChange, PiLaunchRequests, PiLaunchSettings } from "../../contract/pi-launch";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { PiVariables } from "./PiVariables";
import "./pi-launch.css";

type Props = {api:RequestClient<PiLaunchRequests>; harness:Harness; revision:number; setBusy:(message:string)=>void; changed?:()=>void};

export function HarnessLaunch({api, harness, revision, setBusy, changed}:Props) {
  const [settings, setSettings] = useState<PiLaunchSettings>();
  const [variableRevision,setVariableRevision]=useState<string>();
  const [editRevision,setEditRevision]=useState<string>();
  const [pending, setPending] = useState("");
  const [error, setError] = useState("");
  const [retry, setRetry] = useState(0);
  useEffect(()=>{
    let active=true;
    setSettings(undefined);
    setError("");
    api.piLaunchSettings({harness}).then(result=>{
      if (!active) return;
      setSettings(result);
    },reason=>{ if (active) setError(requestError(reason)); });
    return ()=>{ active=false; };
  },[api,harness,revision,retry]);

  async function run(message:string, task:()=>Promise<void>) {
    if (pending) return;
    setPending(message);
    setBusy(message);
    setError("");
    try { await task(); } catch (reason) { setError(requestError(reason)); }
    finally { setPending(""); setBusy(""); }
  }
  const save=(change:PiLaunchChange)=>{
    return run(translate("実行設定を保存中…"),async()=>{
      if (change.action==="set" && change.id && editRevision!==settings!.revision) {
        throw new Error("別の画面で実行設定が変更されました。編集をキャンセルして開き直してください。");
      }
      const next=await api.changePiLaunch({harness,revision:settings!.revision,change});
      if (change.action==="set") {
        setVariableRevision(next.revision);
        setEditRevision(undefined);
      } else if (editRevision===settings!.revision) {
        setEditRevision(next.revision);
      }
      setSettings(next);
      changed?.();
    });
  };
  return <><fieldset className="harness-launch" disabled={!settings || !!pending} aria-busy={!!pending} onKeyDown={event=>{
    if (event.key!=="Enter" || event.nativeEvent.isComposing || !(event.target instanceof HTMLInputElement) || !event.target.closest(".pi-edit")) return;
    event.preventDefault();
    event.currentTarget.querySelector<HTMLButtonElement>(".pi-edit .pi-save:enabled")?.click();
  }}>
    <PiVariables inline onEdit={existing=>setEditRevision(existing ? settings?.revision : undefined)} key={variableRevision} rows={settings?.variables ?? []} save={change=>void save(change)}
      clearError={()=>setError("")}/>
    <small>{translate("起動設定は個別に保存され、次回の起動から反映されます。")}</small>
    {pending && <p role="status">{pending}</p>}
  </fieldset>
  {error && <div role="alert" className="harness-error">{error}{!settings && <button type="button" onClick={()=>setRetry(retry+1)}>{translate("再試行")}</button>}</div>}
  </>;
}
