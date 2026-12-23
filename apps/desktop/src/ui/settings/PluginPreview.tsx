import { useLayoutEffect, useRef, useState } from "react";
import { ArrowUpRight, ChevronRight, FileText, WandSparkles } from "lucide-react";
import type { ViewRequests } from "../../contract/agent-views";
import { pluginSource, type PluginInfo, type PluginPackage, type PluginSettingsRequests } from "../../contract/chat-plugins";
import type { RequestClient } from "../../contract/request";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError, translate } from "../language";

type Props = {
  api:RequestClient<PluginSettingsRequests & Pick<ViewRequests,"openViewLink">>;
  added:(items:PluginInfo[])=>void;
  close:()=>void;
};

function Resources({name,version,resources}:PluginPackage) {
  return <div className="plugin-resources">
    <b><bdi>{name}</bdi> · {version}</b>
    <small>{translate("内容を確認し、信頼できるものだけを追加してください。拡張コードやテーマは読み込みません。")}</small>
    <div className="plugin-list">{resources.map(({name,kind,description,body}) => {
      const Icon = kind === "skill" ? WandSparkles : FileText;
      return <details key={`${kind}/${name}`}><summary>
        <Icon aria-hidden="true"/><span><bdi>{name}</bdi><small>{description}</small></span>
        <small>{translate(kind === "skill" ? "スキル" : "プロンプト")}</small><ChevronRight aria-hidden="true"/>
      </summary><pre dir="auto">{body}</pre></details>;
    })}</div>
  </div>;
}

export function PluginPreview({api,added,close}:Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const sourceField = useRef<HTMLInputElement>(null);
  const request = useRef<string | undefined>(undefined);
  const [source, setSource] = useState("");
  const [contents, setContents] = useState<PluginPackage>();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const saving = pending && !!contents;
  function discard() {
    const id = request.current;
    request.current = undefined;
    if (id) void api.cancelPlugin({id}).catch(() => {});
  }
  useLayoutEffect(() => {
    const element = dialog.current!;
    element.showModal();
    return () => { discard(); element.close(); };
  }, []);
  useLayoutEffect(() => {
    if (contents) dialog.current?.querySelector("summary")?.focus();
    else sourceField.current?.focus();
  }, [contents]);

  async function inspect() {
    if (!source.trim() || pending || request.current) return;
    const id = crypto.randomUUID();
    request.current = id;
    setPending(true);
    setError("");
    try {
      pluginSource(source);
      const result = await api.inspectPlugin({id,source});
      if (request.current === id) setContents(result);
    } catch (reason) {
      if (request.current === id) { discard(); setError(requestError(reason)); }
    } finally { setPending(false); }
  }

  async function install() {
    if (pending || !request.current) return;
    setPending(true);
    try {
      const list = await api.installPlugin({id:request.current});
      request.current = undefined;
      added(list);
    } catch (reason) { setError(requestError(reason)); }
    finally { setPending(false); }
  }

  return <dialog ref={dialog} className="settings plugin-preview" aria-labelledby="plugin-title" data-unsaved={!!source || undefined}
    onClick={event => { if (!saving && clickedBackdrop(event)) close(); }}
    onCancel={event => { event.preventDefault(); if (!saving) close(); }}>
    <h2 id="plugin-title">{translate(contents ? "追加する内容を確認" : "プラグインを追加")}</h2>
    {contents ? <Resources {...contents}/> : <>
      <label>{translate("パッケージの取得先")}
        <input type="text" spellCheck={false} dir="ltr" autoComplete="off" maxLength={512} ref={sourceField} readOnly={pending}
          placeholder="npm:@team/meeting-tools" value={source} onChange={event => { setError(""); setSource(event.target.value); }}
          onKeyDown={event => {
            if (event.key !== "Enter" || event.nativeEvent.isComposing || event.keyCode === 229) return;
            event.preventDefault();
            if (!event.repeat) void inspect();
          }}/>
      </label>
      <small>{translate("npm:パッケージ名 または公開 Git リポジトリの HTTPS URL を入力します。取得後に追加する内容を確認できます。")}</small>
      <button type="button" className="plugin-catalog" disabled={pending} onClick={() => void api.openViewLink({href:"https://pi.dev/packages"}).catch(reason => setError(requestError(reason)))}>
        {translate("Pi カタログを開く")}<ArrowUpRight aria-hidden="true"/></button>
    </>}
    {error && <p role="alert">{error}</p>}
    {pending && <small role="status">{translate(contents ? "追加中…" : "パッケージを取得中…")}</small>}
    <div className="pi-actions">
      {contents && <button type="button" className="pi-secondary" disabled={pending} onClick={() => { discard(); setError(""); setContents(undefined); }}>{translate("戻る")}</button>}
      <button type="button" disabled={saving} onClick={close}>{translate("キャンセル")}</button>
      <button type="button" className="pi-save" disabled={pending || !source.trim()} onClick={contents ? install : inspect}>
        {translate(contents ? "追加" : "内容を確認")}</button>
    </div>
  </dialog>;
}
