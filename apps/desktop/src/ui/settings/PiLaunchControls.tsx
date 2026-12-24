import { Braces, ChevronRight, Server } from "lucide-react";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { PiLaunchChange, PiLaunchRequests, PiLaunchSettings } from "../../contract/pi-launch";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { PiVariables } from "./PiVariables";
import "./pi-launch.css";

type Props = {api: RequestClient<PiLaunchRequests>; disabled: boolean; changed?:()=>void};
type Page = "registry" | "environment";
type DialogProps = Pick<Props, "api"> & {
  page: Page; settings: PiLaunchSettings; saved: (next: PiLaunchSettings) => void; close: () => void;
};

function LaunchValue({initial, save, close}: {initial: string; save: (value: string) => void; close: () => void}) {
  const [value, setValue] = useState(initial);
  return <>
    <p id="pi-launch-help">{translate("次に Pi をインストールするときの取得先です。インストール済みの Pi やほかのアプリには影響しません。")}</p>
    <label>{translate("レジストリ URL")}
      <input type="text" inputMode="url" dir="ltr" spellCheck={false} autoComplete="off" value={value}
        placeholder="https://registry.example.com/" onChange={event => setValue(event.target.value)}/>
    </label>
    <small>{translate("空欄では既定の取得先を使います。認証情報は入力しないでください。")}</small>
    <div className="pi-actions">
      <button type="button" className="pi-secondary" disabled={!value} onClick={() => setValue("")}>{translate("既定に戻す")}</button>
      <button type="button" onClick={close}>{translate("キャンセル")}</button>
      <button type="button" className="pi-save" disabled={value.trim() === initial} onClick={() => save(value)}>{translate("保存")}</button>
    </div>
  </>;
}

function LaunchDialog({api, page, settings, saved, close}: DialogProps) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const registry = page === "registry";
  useLayoutEffect(() => {
    const element = dialog.current!;
    element.showModal();
    return () => element.close();
  }, []);

  async function save(change: PiLaunchChange) {
    if (pending) return;
    setPending(true);
    setError("");
    try {
      saved(await api.changePiLaunch({revision: settings.revision, change}));
      if (registry) close();
    } catch (reason) { setError(requestError(reason)); }
    finally { setPending(false); }
  }

  return <dialog ref={dialog} className="settings pi-launch-dialog" aria-labelledby="pi-launch-title" aria-describedby="pi-launch-help"
    onCancel={event => {
      if (event.currentTarget !== event.target) return;
      event.preventDefault();
      if (!pending) close();
    }} onKeyDown={event => {
      if (event.key !== "Enter" || event.nativeEvent.isComposing || !(event.target instanceof HTMLInputElement)) return;
      event.preventDefault();
      event.currentTarget.querySelector<HTMLButtonElement>(".pi-save:enabled")?.click();
    }}>
    <h2 id="pi-launch-title">{translate(registry ? "npm レジストリ" : "Pi の環境変数")}</h2>
    <fieldset disabled={pending} aria-busy={pending}>
      {registry ? <LaunchValue initial={settings.registry} save={registry => save({action:"registry", registry})} close={close}/> :
        <PiVariables key={settings.revision} rows={settings.variables} save={save} close={close} clearError={() => setError("")}/>}
    </fieldset>
    {pending && <p role="status">{translate("実行設定を保存中…")}</p>}
    {error && <p role="alert">{error}</p>}
  </dialog>;
}

export function PiLaunchControls({api, disabled, changed}: Props) {
  const [settings, setSettings] = useState<PiLaunchSettings>();
  const [page, setPage] = useState<Page>();
  const [error, setError] = useState("");
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    let active = true;
    setError("");
    api.piLaunchSettings({}).then(result => { if (active) setSettings(result); }, reason => {
      if (active) setError(requestError(reason));
    });
    return () => { active = false; };
  }, [api, retry]);
  return <div className="pi-launch-controls">
    <div data-setting="agents.registry" tabIndex={-1}>
      <button type="button" disabled={disabled || !settings} aria-haspopup="dialog" onClick={() => setPage("registry")}>
        <Server aria-hidden="true"/>{translate("npm レジストリ")}
        <small>{settings && translate(settings.registry ? "カスタム" : "既定の取得先")}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>
    <div data-setting="agents.environment" tabIndex={-1}>
      <button type="button" disabled={disabled || !settings} aria-haspopup="dialog" onClick={() => setPage("environment")}>
        <Braces aria-hidden="true"/>{translate("Pi の環境変数")}
        <small>{settings && translate("設定済み：{0} 件", settings.variables.length)}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>
    {error && <div role="alert">{error}<button type="button" onClick={() => setRetry(retry + 1)}>{translate("再試行")}</button></div>}
    {page && settings && <LaunchDialog api={api} page={page} settings={settings} saved={next=>{setSettings(next);changed?.();}} close={() => setPage(undefined)}/>}
  </div>;
}
