import { createSignal, createEffect, createMemo, Show, untrack } from "solid-js";
import { LogIn, Pencil, Plus, Trash2 } from "@lucide/solid";
import type { Connection, ConnectionAction, ConnectionRequests } from "../../contract/connections";
import { clickedBackdrop } from "../dialog-backdrop";
import type { RequestClient } from "../../contract/request";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { SettingsSection } from "./SettingRow";
import type { SavedMcp } from "./mcp-choices";
import { McpImportDialog } from "./McpImportDialog";
import { McpCandidates, ServerInfo } from "./McpCandidates";
import "./connections.css";

function serverLabel(row:Connection) {
  return row.source==="Unity" ? `${row.name} (${row.host})` : row.name;
}

export function ConnectionSettings(props:{openAccounts:()=>void;disabled:boolean;lock:(active:boolean)=>void;api:RequestClient<ConnectionRequests>;reload:()=>void}) {
  const t=createTranslator();
  const {api,reload,lock,openAccounts}=untrack(()=>props);
  const [state,setState]=createSignal<ConnectionRequests["connections"]["response"]>();
  const [editing,setEditing]=createSignal<SavedMcp|"new">();
  const [removing,setRemoving]=createSignal<Connection>();
  const [workspace,setWorkspace]=createSignal("");
  const [service,setService]=createSignal("");
  const [modelWorkspace,setModelWorkspace]=createSignal("");
  const modelHost=createMemo(()=>state()?.accounts.includes(modelWorkspace()) ? modelWorkspace() : state()?.accounts[0]);
  const [model,setModel]=createSignal("");
  const [busy,setBusy]=createSignal("");
  let login=false;
  let confirm!:HTMLDialogElement;
  const [error,setError]=createSignal("");
  const host=createMemo(()=>state()?.accounts.includes(workspace()) ? workspace() : state()?.accounts[0]);
  function select(value:string) {
    setWorkspace(value);
    setService("");
  }
  async function run(action:string,task:()=>Promise<void>) {
    setBusy(action);
    setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally { login=false;setBusy(""); }
  }
  function change(input:ConnectionAction) {
    if (input.action!=="read" && busy()) return;
    const accounts=input.action==="model" || input.action==="removeModel" || input.action==="login";
    if (accounts) lock(true);
    void run(input.action,async()=>{
      login=input.action==="login";
      try { setState(await api.connections(input)); }
      catch (reason) {
        // Service consent can invalidate registrations before the browser returns.
        if (login) {
          setState(await api.connections({action:"read"}));
          reload();
        }
        throw reason;
      }
      if (accounts) reload();
      if (input.action==="add") setService("");
      if (input.action==="model") setModel("");
    }).finally(()=>{if (accounts) lock(false);});
  }
  createEffect(()=>true,()=>{
    change({action:"read"});
    return ()=>{if (login) void api.connections({action:"cancel"}).catch(()=>{});};
  });
  return <div class="connection-settings">
    {error() && <p role="alert">{error()} {!state() && <button type="button" disabled={!!busy()} onClick={()=>change({action:"read"})}>{t("再試行")}</button>}</p>}
    {busy() && <div role="status">{t("接続を処理中…")}
      {busy()==="login" && <button type="button" onClick={()=>void api.connections({action:"cancel"}).catch(e=>setError(requestError(e)))}>{t("キャンセル")}</button>}
    </div>}
    <fieldset disabled={props.disabled || !!busy()}>
      <SettingsSection title={<span class="mcp-toolbar">{t("MCP サーバー")}
        <button type="button" class="mcp-add" onClick={()=>setEditing("new")}><Plus aria-hidden="true"/>{t("サーバーを追加")}</button>
      </span>} description={t("チャットと Bot のオートメーションで接続します。自動実行では読み取り専用のツールを使います。stdio は接続時にコマンドを実行するため、信頼できる設定だけを有効にしてください。")}>
        {state()?.servers.length===0 && <small>{t("MCP サーバーは未登録です。")}</small>}
        {state()?.servers.map(row=><div class="mcp-managed" data-unity={row.source==="Unity" || undefined}>
          <ServerInfo name={row.name} stdio={row.source!=="Unity" && row.type==="stdio"}
            endpoint={row.source==="Unity" ? row.host : row.endpoint}/>
          <div class="mcp-actions">
            <input type="checkbox" role="switch" aria-label={t("{0} をチャットとオートメーションで使用",serverLabel(row))}
              checked={row.enabled.includes("Pi")}
              onChange={e=>{
                const enabled=e.currentTarget.checked;
                e.currentTarget.checked=!enabled;
                change({action:"enable",id:row.id,harness:"Pi",enabled});
              }}/>
            {row.source==="Unity" ?
              <button type="button" aria-description={t("サービスにログイン")} aria-label={t("{0} にログイン",serverLabel(row))}
                onClick={()=>change({action:"login",host:row.host,service:row.name})}><LogIn aria-hidden="true"/></button> :
              <button type="button" aria-label={t("{0} を編集",serverLabel(row))}
                onClick={()=>setEditing(row)}><Pencil aria-hidden="true"/></button>}
            <button type="button" aria-label={t("{0} を削除",serverLabel(row))}
              onClick={()=>{setRemoving(row);confirm?.showModal();}}><Trash2 aria-hidden="true"/></button>
          </div>
          {!!state()!.unavailable[row.id]?.length && <small role="status">{t("前回の接続に失敗しました。次のチャットで再試行します。対象：{0}",state()!.unavailable[row.id].join(", "))}</small>}
        </div>)}
      </SettingsSection>
      <Show when={editing()} keyed>{choice=><McpImportDialog api={api} choice={choice==="new" ? undefined : choice} saved={setState} close={()=>setEditing(undefined)}/>}</Show>
      <dialog class="settings ai-confirm" ref={confirm} aria-label={t("削除")} onClick={e=>{if (clickedBackdrop(e)) confirm?.close();}}>
        <h2>{t("「{0}」を Dahlia から削除しますか？",removing() ? serverLabel(removing()!) : "")}</h2>
        {removing() && removing()?.source!=="Unity" && <p>{t("この Mac のキーチェーンから接続設定も削除されます。")}</p>}
        <div class="actions">
          <button type="button" onClick={()=>confirm?.close()}>{t("キャンセル")}</button>
          <button type="button" class="disconnect" onClick={()=>{confirm?.close();if (removing()) change({action:"remove",id:removing()!.id});}}>{t("削除")}</button>
        </div>
      </dialog>
      <Show when={state()}>{current=>
        <Show when={host() ?? "local"} keyed>{key=><McpCandidates api={api} servers={current().servers} host={key==="local" ? undefined : key} saved={setState}/>}</Show>
      }</Show>
      <SettingsSection title="Databricks · Unity Gateway" description={t("モデルと MCP で同じ Databricks アカウントを使います。")}>
        <div>{host() && <select aria-label={t("対象ワークスペース")} value={host()} onChange={e=>select(e.target.value)}>
          {state()?.accounts.map(item=><option value={item}>{state()!.workspaceNames?.[item] ? state()!.workspaceNames?.[item]+" · "+item : item}</option>)}</select>}
          <button type="button" onClick={openAccounts}>{t("AI アカウントを開く")}</button></div>
        {host() && <>
          <div><input aria-label={t("MCP サービス名")} placeholder="catalog.schema.service" value={service()} onInput={e=>setService(e.target.value)}/>
            <button type="button" disabled={!service().trim()} onClick={()=>change({action:"add",host:host()!,service:service().trim()})}>{t("サービスを直接追加")}</button></div>
          <small>{t("再ログインするとこの接続の MCP はオフになります。解除するとこの接続の MCP を削除します。")}</small>
        </>}
      </SettingsSection>
      <details class="account-advanced"><summary>{t("詳細設定")}</summary>
      {modelHost() && <SettingsSection title={t("AI アカウント")}>
          <select aria-label={t("AI アカウント")} value={modelHost()} onChange={e=>{setModelWorkspace(e.target.value);setModel("");}}>
            {state()?.accounts.map(item=><option>{item}</option>)}</select>
          <div><input aria-label={t("モデルサービス名")} placeholder="system.ai.…" value={model()} onInput={e=>setModel(e.target.value)}/>
            <button type="button" disabled={!model().trim()} onClick={()=>change({action:"model",host:modelHost()!,service:model().trim(),harness:"Pi"})}>{t("モデルを追加")}</button></div>
          {state()?.models.filter(item=>item.host===modelHost() && item.harness==="Pi").map(item=><div><span>{item.service}</span>
            <button type="button" onClick={()=>change({action:"removeModel",id:item.id})}>{t("削除")}</button></div>)}
      </SettingsSection>}
      <Show when={state()}>{current=><SettingsSection title="Dahlia CLI" description={current().link}>
        <div><label><input type="checkbox" checked={current().linked} onChange={e=>{
          const enabled=e.currentTarget.checked;
          e.currentTarget.checked=!enabled;
          change({action:"link",enabled});
        }}/>{t("シンボリックリンクを作成")}</label></div>
      </SettingsSection>}</Show>
      </details>
    </fieldset>
  </div>;
}
