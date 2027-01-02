import { createSignal, createEffect, Show } from "solid-js";
import { ArrowUpRight, ChevronRight, FileText, WandSparkles } from "@lucide/solid";
import type { ViewRequests } from "../../contract/agent-views";
import { pluginSource, type PluginInfo, type PluginPackage, type PluginSettingsRequests } from "../../contract/chat-plugins";
import type { RequestClient } from "../../contract/request";
import { clickedBackdrop } from "../dialog-backdrop";
import { createTranslator } from "../language";
import { requestError } from "../language-core";

type Props = {
  api:RequestClient<PluginSettingsRequests & Pick<ViewRequests,"openViewLink">>;
  added:(items:PluginInfo[])=>void;
  close:()=>void;
};

function Resources({name,version,resources}:PluginPackage) {
  const translate=createTranslator();
  return <div class="plugin-resources">
    <b><bdi>{name}</bdi> · {version}</b>
    <small>{translate("内容を確認し、信頼できるものだけを追加してください。拡張コードやテーマは読み込みません。")}</small>
    <div class="plugin-list">{resources.map(({name,kind,description,body}) => {
      const Icon = kind === "skill" ? WandSparkles : FileText;
      return <details><summary>
        <Icon aria-hidden="true"/><span><bdi>{name}</bdi><small>{description}</small></span>
        <small>{translate(kind === "skill" ? "スキル" : "プロンプト")}</small><ChevronRight aria-hidden="true"/>
      </summary><pre dir="auto">{body}</pre></details>;
    })}</div>
  </div>;
}

export function PluginPreview({api,added,close}:Props) {
  const translate=createTranslator();
  let dialog!:HTMLDialogElement;
  let sourceField!:HTMLInputElement;
  let request:string|undefined;
  const [source, setSource] = createSignal("");
  const [contents, setContents] = createSignal<PluginPackage>();
  const [pending, setPending] = createSignal(false);
  const [error, setError] = createSignal("");
  const saving = () => pending() && !!contents();
  function discard() {
    const id = request;
    request = undefined;
    if (id) void api.cancelPlugin({id}).catch(() => {});
  }
  createEffect(()=>true,()=> {
    const element = dialog!;
    element.showModal();
    return () => { discard(); element.close(); };
  });
  createEffect(contents,value=> {
    if (value) dialog?.querySelector("summary")?.focus();
    else sourceField?.focus();
  });

  async function inspect() {
    if (!source().trim() || pending() || request) return;
    const id = crypto.randomUUID();
    request = id;
    setPending(true);
    setError("");
    try {
      pluginSource(source());
      const result = await api.inspectPlugin({id,source:source()});
      if (request === id) setContents(result);
    } catch (reason) {
      if (request === id) { discard(); setError(requestError(reason)); }
    } finally { setPending(false); }
  }

  async function install() {
    if (pending() || !request) return;
    setPending(true);
    try {
      const list = await api.installPlugin({id:request});
      request = undefined;
      added(list);
    } catch (reason) { setError(requestError(reason)); }
    finally { setPending(false); }
  }

  return <dialog ref={dialog} class="settings plugin-preview" aria-labelledby="plugin-title" data-unsaved={!!source() || undefined}
    onClick={event => { if (!saving() && clickedBackdrop(event)) close(); }}
    onCancel={event => { event.preventDefault(); if (!saving()) close(); }}>
    <h2 id="plugin-title">{translate(contents() ? "追加する内容を確認" : "プラグインを追加")}</h2>
    <Show when={contents()} keyed fallback={<>
      <label>{translate("パッケージの取得先")}
        <input type="text" spellcheck={false} dir="ltr" autocomplete="off" maxlength={512} ref={sourceField} readonly={pending()}
          placeholder="npm:@team/meeting-tools" value={source()} onInput={event => { setError(""); setSource(event.currentTarget.value); }}
          onKeyDown={event => {
            if (event.key !== "Enter" || event.isComposing || event.keyCode === 229) return;
            event.preventDefault();
            if (!event.repeat) void inspect();
          }}/>
      </label>
      <small>{translate("npm:パッケージ名 または公開 Git リポジトリの HTTPS URL を入力します。取得後に追加する内容を確認できます。")}</small>
      <button type="button" class="plugin-catalog" disabled={pending()} onClick={() => void api.openViewLink({href:"https://pi.dev/packages"}).catch(reason => setError(requestError(reason)))}>
        {translate("Pi カタログを開く")}<ArrowUpRight aria-hidden="true"/></button>
    </>}>{item=><Resources {...item}/>}</Show>
    {error() && <p role="alert">{error()}</p>}
    {pending() && <small role="status">{translate(contents() ? "追加中…" : "パッケージを取得中…")}</small>}
    <div class="pi-actions">
      {contents() && <button type="button" class="pi-secondary" disabled={pending()} onClick={() => { discard(); setError(""); setContents(undefined); }}>{translate("戻る")}</button>}
      <button type="button" disabled={saving()} onClick={close}>{translate("キャンセル")}</button>
      <button type="button" class="pi-save" disabled={pending() || !source().trim()} onClick={()=>contents() ? install() : inspect()}>
        {translate(contents() ? "追加" : "内容を確認")}</button>
    </div>
  </dialog>;
}
