import { Braces, ChevronRight, Server } from "lucide-react";
import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { Harness, PiLaunchChange, PiLaunchRequests, PiLaunchSettings } from "../../contract/pi-launch";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { PiVariables } from "./PiVariables";
import "./pi-launch.css";

type Props = {api: RequestClient<PiLaunchRequests>; disabled: boolean; harness?:Harness; changed?:()=>void};
type Page = "registry" | "environment" | "binary";
type DialogProps = Pick<Props, "api"|"harness"> & {
  page: Page; settings: PiLaunchSettings; saved: (next: PiLaunchSettings) => void; close: () => void;
};

function LaunchValue({initial, save, close, binary}: {binary:boolean;initial: string; save: (value: string) => void; close: () => void}) {
  const [value, setValue] = useState(initial);
  return <>
    <p id="pi-launch-help">{translate(binary ? "信頼できる実行ファイルの絶対パスを指定してください。空欄で既定に戻ります。" : "次に Pi をインストールするときの取得先です。インストール済みの Pi やほかのアプリには影響しません。")}</p>
    <label>{translate(binary ? "実行ファイルのパス" : "レジストリ URL")}
      <input type="text" inputMode="url" dir="ltr" spellCheck={false} autoComplete="off" value={value}
        placeholder={binary ? "/usr/local/bin/…" : "https://registry.example.com/"} onChange={event => setValue(event.target.value)}/>
    </label>
    {!binary && <small>{translate("空欄では既定の取得先を使います。認証情報は入力しないでください。")}</small>}
    <div className="pi-actions">
      <button type="button" className="pi-secondary" disabled={!value} onClick={() => setValue("")}>{translate("既定に戻す")}</button>
      <button type="button" onClick={close}>{translate("キャンセル")}</button>
      <button type="button" className="pi-save" disabled={value.trim() === initial} onClick={() => save(value)}>{translate("保存")}</button>
    </div>
  </>;
}

function LaunchDialog({api, harness="Pi", page, settings, saved, close}: DialogProps) {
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
      saved(await api.changePiLaunch({harness,revision: settings.revision, change}));
      if (page!=="environment") close();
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
    <h2 id="pi-launch-title">{registry ? translate("npm レジストリ") : harness+" · "+translate(page==="binary" ? "実行ファイルのパス" : "環境変数")}</h2>
    <fieldset disabled={pending} aria-busy={pending}>
      {page!=="environment" ? <LaunchValue binary={!registry} initial={registry ? settings.registry : settings.binary ?? ""} save={value => save(registry ? {action:"registry", registry:value} : {action:"binary",binary:value.trim()})} close={close}/> :
        <PiVariables harness={harness} key={settings.revision} rows={settings.variables} save={save} close={close} clearError={() => setError("")}/>}
    </fieldset>
    {pending && <p role="status">{translate("実行設定を保存中…")}</p>}
    {error && <p role="alert">{error}</p>}
  </dialog>;
}

export function PiLaunchControls({api, disabled,harness,changed}: Props) {
  const [settings, setSettings] = useState<PiLaunchSettings>();
  const [page, setPage] = useState<Page>();
  const [error, setError] = useState("");
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    let active = true;
    setError("");
    api.piLaunchSettings({harness}).then(result => { if (active) setSettings(result); }, reason => {
      if (active) setError(requestError(reason));
    });
    return () => { active = false; };
  }, [api, retry,harness]);
  return <div className="pi-launch-controls">
    {harness ? <div><button type="button" disabled={disabled || !settings} aria-haspopup="dialog" onClick={()=>setPage("binary")}>
      <Server aria-hidden/>{translate(harness==="Pi" ? "Bun のパス" : "実行ファイルのパス")}
      <small><bdi>{settings?.binary || (harness==="Pi" ? translate("内蔵 Bun") : harness.toLowerCase())}</bdi></small><ChevronRight aria-hidden/>
    </button></div> : <div data-setting="agents.registry" tabIndex={-1}>
      <button type="button" disabled={disabled || !settings} aria-haspopup="dialog" onClick={() => setPage("registry")}>
        <Server aria-hidden="true"/>{translate("npm レジストリ")}
        <small>{settings && translate(settings.registry ? "カスタム" : "既定の取得先")}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>}
    <div data-setting={harness ? undefined : "agents.environment"} tabIndex={-1}>
      <button type="button" disabled={disabled || !settings} aria-haspopup="dialog" onClick={() => setPage("environment")}>
        <Braces aria-hidden="true"/>{translate(harness ? "環境変数" : "Pi の環境変数")}
        <small>{settings && translate("設定済み：{0} 件", settings.variables.length)}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>
    {error && <div role="alert">{error}<button type="button" onClick={() => setRetry(retry + 1)}>{translate("再試行")}</button></div>}
    {page && settings && <LaunchDialog api={api} harness={harness} page={page} settings={settings} saved={next=>{setSettings(next);changed?.();}} close={() => setPage(undefined)}/>}
  </div>;
}
