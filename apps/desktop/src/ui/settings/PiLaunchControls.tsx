import { Braces, ChevronRight, Server } from "@lucide/solid";
import { createSignal, createEffect, Show, untrack } from "solid-js";
import type { PiLaunchChange, PiLaunchRequests, PiLaunchSettings } from "../../contract/pi-launch";
import type { RequestClient } from "../../contract/request";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { PiVariables } from "./PiVariables";
import "./pi-launch.css";

type Props = {api: RequestClient<PiLaunchRequests>; disabled: boolean; changed?:()=>void};
type Page = "registry" | "environment";
type DialogProps = Pick<Props, "api"> & {
  page: Page; settings: PiLaunchSettings; saved: (next: PiLaunchSettings) => void; close: () => void;
};

function LaunchValue({initial, save, close}: {initial: string; save: (value: string) => void; close: () => void}) {
  const translate=createTranslator();
  const [value, setValue] = createSignal(initial);
  return <>
    <p id="pi-launch-help">{translate("プラグインと Web ツールの取得先です。")}</p>
    <label>{translate("レジストリ URL")}
      <input type="text" inputmode="url" dir="ltr" spellcheck={false} autocomplete="off" value={value()}
        placeholder="https://registry.example.com/" onInput={event => setValue(event.currentTarget.value)}/>
    </label>
    <small>{translate("空欄では既定の取得先を使います。認証情報は入力しないでください。")}</small>
    <div class="pi-actions">
      <button type="button" class="pi-secondary" disabled={!value()} onClick={() => setValue("")}>{translate("既定に戻す")}</button>
      <button type="button" onClick={close}>{translate("キャンセル")}</button>
      <button type="button" class="pi-save" disabled={value().trim() === initial} onClick={() => save(value())}>{translate("保存")}</button>
    </div>
  </>;
}

function LaunchDialog(props:DialogProps) {
  const {api,page,saved,close}=props;
  const translate=createTranslator();
  let dialog!:HTMLDialogElement;
  const [pending, setPending] = createSignal(false);
  const [error, setError] = createSignal("");
  const registry = page === "registry";
  createEffect(()=>true,()=> {
    const element = dialog!;
    element.showModal();
    return () => element.close();
  });

  async function save(change: PiLaunchChange) {
    if (pending()) return;
    setPending(true);
    setError("");
    try {
      saved(await api.changePiLaunch({revision: props.settings.revision, change}));
      if (registry) close();
    } catch (reason) { setError(requestError(reason)); }
    finally { setPending(false); }
  }

  return <dialog ref={dialog} class="settings pi-launch-dialog" aria-labelledby="pi-launch-title" aria-describedby="pi-launch-help"
    onCancel={event => {
      if (event.currentTarget !== event.target) return;
      event.preventDefault();
      if (!pending()) close();
    }} onKeyDown={event => {
      if (event.key !== "Enter" || event.isComposing || !event.target.matches("input") || event.keyCode===229) return;
      event.preventDefault();
      event.currentTarget.querySelector<HTMLButtonElement>(".pi-save:enabled")?.click();
    }}>
    <h2 id="pi-launch-title">{translate(registry ? "npm レジストリ" : "Pi の環境変数")}</h2>
    <fieldset disabled={pending()} aria-busy={pending() ? "true" : "false"}>
      {registry ? <LaunchValue initial={untrack(()=>props.settings.registry)} save={registry => save({action:"registry", registry})} close={close}/> :
        <Show when={props.settings} keyed>{value=><PiVariables rows={value.variables} save={save} close={close} clearError={() => setError("")}/>}</Show>}
    </fieldset>
    {pending() && <p role="status">{translate("実行設定を保存中…")}</p>}
    {error() && <p role="alert">{error()}</p>}
  </dialog>;
}

export function PiLaunchControls(props:Props) {
  const {api,changed}=props;
  const translate=createTranslator();
  const [settings, setSettings] = createSignal<PiLaunchSettings>();
  const [page, setPage] = createSignal<Page>();
  const [error, setError] = createSignal("");
  const [retry, setRetry] = createSignal(0);
  createEffect(retry,()=> {
    let active = true;
    setError("");
    api.piLaunchSettings({}).then(result => { if (active) setSettings(result); }, reason => {
      if (active) setError(requestError(reason));
    });
    return () => { active = false; };
  });
  return <div class="pi-launch-controls">
    <div data-setting="agents.registry" tabindex={-1}>
      <button type="button" disabled={props.disabled || !settings()} aria-haspopup="dialog" onClick={() => setPage("registry")}>
        <Server aria-hidden="true"/>{translate("npm レジストリ")}
        <small>{settings() && translate(settings()!.registry ? "カスタム" : "既定の取得先")}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>
    <div data-setting="agents.environment" tabindex={-1}>
      <button type="button" disabled={props.disabled || !settings()} aria-haspopup="dialog" onClick={() => setPage("environment")}>
        <Braces aria-hidden="true"/>{translate("Pi の環境変数")}
        <small>{settings() && translate("設定済み：{0} 件", settings()!.variables.length)}</small><ChevronRight aria-hidden="true"/>
      </button>
    </div>
    {error() && <div role="alert">{error()}<button type="button" onClick={() => setRetry(retry() + 1)}>{translate("再試行")}</button></div>}
    <Show when={page()} keyed>{id=><LaunchDialog api={api} page={id} settings={settings()!} saved={next=>{setSettings(next);changed?.();}} close={() => setPage(undefined)}/>}</Show>
  </div>;
}
