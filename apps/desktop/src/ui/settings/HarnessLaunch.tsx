import type { PreferenceRequests } from "../../contract/preferences";
import { useEffect, useState } from "react";
import type { Harness, PiLaunchChange, PiLaunchRequests, PiLaunchSettings } from "../../contract/pi-launch";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { PiVariables } from "./PiVariables";
import "./pi-launch.css";

type Runtime = {managed:boolean; managedInstalled:boolean; removed:()=>void; installed:boolean};
type Props = {api:RequestClient<PiLaunchRequests & Pick<PreferenceRequests,"uninstallPi">>; harness:Harness; revision:number; setBusy:(message:string)=>void; runtime?:Runtime; changed?:()=>void};

export function HarnessLaunch({api, harness, revision, setBusy, runtime, changed}:Props) {
  const [settings, setSettings] = useState<PiLaunchSettings>();
  const [variableRevision,setVariableRevision]=useState<string>();
  const [editRevision,setEditRevision]=useState<string>();
  const [binary, setBinary] = useState("");
  const [pending, setPending] = useState("");
  const [error, setError] = useState("");
  const [retry, setRetry] = useState(0);
  const [confirmRemove,askRemove]=useState(false);
  const managed=settings?.managed ?? runtime?.managed ?? false;
  useEffect(()=>{
    let active=true;
    setSettings(undefined);
    setError("");
    api.piLaunchSettings({harness}).then(result=>{
      if (!active) return;
      setSettings(result);
      setBinary(result.binary ?? "");
    },reason=>{ if (active) setError(requestError(reason)); });
    return ()=>{ active=false; };
  },[api,harness,revision,retry]);

  async function run(message:string, task:()=>Promise<void>) {
    if (pending) return;
    setPending(message);
    askRemove(false);
    setBusy(message);
    setError("");
    try { await task(); } catch (reason) { setError(requestError(reason)); }
    finally { setPending(""); setBusy(""); }
  }
  const save=(change:PiLaunchChange)=>{
    const install=change.action==="managed" && change.managed && !runtime?.managedInstalled;
    return run(translate(install ? "インストール中…" : "実行設定を保存中…"),async()=>{
      if (change.action==="set" && change.id && editRevision!==settings!.revision) {
        throw new Error("別の画面で実行設定が変更されました。編集をキャンセルして開き直してください。");
      }
      const next=await api.changePiLaunch({harness,revision:settings!.revision,change});
      if (change.action==="set") {
        setVariableRevision(next.revision);
        setEditRevision(undefined);
      } else if (editRevision===settings!.revision) {
        // Only our own path or source change can advance an open edit.
        setEditRevision(next.revision);
      }
      setSettings(next);
      setBinary(next.binary ?? "");
      changed?.();
    });
  };
  function commit() {
    if (settings && binary.trim()!==(settings.binary ?? "")) void save({action:"binary",binary:binary.trim()});
  }

  return <><fieldset className="harness-launch" disabled={!settings || !!pending} aria-busy={!!pending} onKeyDown={event=>{
    if (event.key!=="Enter" || event.nativeEvent.isComposing || !(event.target instanceof HTMLInputElement) || !event.target.closest(".pi-edit")) return;
    event.preventDefault();
    event.currentTarget.querySelector<HTMLButtonElement>(".pi-edit .pi-save:enabled")?.click();
  }}>
    {runtime && <div className="harness-managed" data-setting={runtime.installed ? undefined : "providers.gateway"} tabIndex={-1}>
      <label>{translate("Dahlia 管理の Pi を使用")}
        <input type="checkbox" role="switch" checked={managed}
          onChange={event=>void save({action:"managed",managed:event.target.checked})}/>
      </label>
      {managed && !runtime.managedInstalled && <button className="quiet" type="button"
        onClick={()=>void save({action:"managed",managed:true})}>{translate("管理版の Pi を再インストール")}</button>}
      {!managed && !runtime.managedInstalled && <small>{translate("オンにすると内蔵 Bun で Pi をインストールします。")}</small>}
      {!managed && runtime.managedInstalled && (confirmRemove ?
        <div className="harness-remove">
          <small>{translate("管理版の Pi だけを削除します。外部の Pi、設定、認証情報は残ります。")}</small>
          <button type="button" onClick={()=>askRemove(false)}>{translate("キャンセル")}</button>
          <button type="button" onClick={()=>void run(translate("アンインストール中…"),async()=>{
            await api.uninstallPi({revision:settings!.revision});
            runtime.removed();
          })}>{translate("アンインストール")}</button>
        </div> :
        <button type="button" className="quiet" onClick={()=>askRemove(true)}>{translate("管理版の Pi をアンインストール")}</button>)}
    </div>}
    {!managed && <div className="harness-field">
      <label htmlFor="harness-binary">{translate("実行ファイルのパス")}</label>
      <input id="harness-binary" aria-describedby="harness-help" type="text" dir="ltr" spellCheck={false} autoComplete="off" value={binary}
        placeholder={harness.toLowerCase()} onChange={event=>setBinary(event.target.value)} onBlur={commit}
        onKeyDown={event=>{
          if (event.nativeEvent.isComposing) return;
          if (event.key==="Enter") { event.preventDefault(); commit(); }
          if (event.key==="Escape" && binary!==(settings?.binary ?? "")) { event.stopPropagation(); setBinary(settings?.binary ?? ""); }
        }}/>
      <small id="harness-help">{translate("信頼できる実行ファイルの絶対パスを指定します。空欄で自動検出します。")}</small>
      {settings?.resolvedBinary && <small><bdi>{settings.resolvedBinary}</bdi></small>}
    </div>}
    <PiVariables inline onEdit={existing=>setEditRevision(existing ? settings?.revision : undefined)} key={variableRevision} rows={settings?.variables ?? []} save={change=>void save(change)}
      clearError={()=>setError("")}/>
    <small>{translate("起動設定は個別に保存され、次回の起動から反映されます。")}</small>
    {pending && <p role="status">{pending}</p>}
  </fieldset>
  {error && <div role="alert" className="harness-error">{error}{!settings && <button type="button" onClick={()=>setRetry(retry+1)}>{translate("再試行")}</button>}</div>}
  </>;
}
