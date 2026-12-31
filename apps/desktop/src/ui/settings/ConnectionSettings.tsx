import { useEffect, useRef, useState } from "react";
import { LogIn, Pencil, Plus, Trash2 } from "lucide-react";
import type { Connection, ConnectionAction, ConnectionRequests } from "../../contract/connections";
import { clickedBackdrop } from "../dialog-backdrop";
import type { RequestClient } from "../../contract/request";
import { requestError, translate as t } from "../language";
import { SettingsSection } from "./SettingRow";
import { McpImportDialog, type SavedMcp } from "./McpImportDialog";
import { McpCandidates, ServerInfo } from "./McpCandidates";
import "./connections.css";

function serverLabel(row:Connection) {
  return row.source==="Unity" ? `${row.name} (${row.host})` : row.name;
}

export function ConnectionSettings({api,reload,disabled,lock,openAccounts}:{openAccounts:()=>void;disabled:boolean;lock:(active:boolean)=>void;api:RequestClient<ConnectionRequests>;reload:()=>void}) {
  const [state,setState]=useState<ConnectionRequests["connections"]["response"]>();
  const [editing,setEditing]=useState<SavedMcp|"new">();
  const [removing,setRemoving]=useState<Connection>();
  const [workspace,setWorkspace]=useState("");
  const [service,setService]=useState("");
  const [modelWorkspace,setModelWorkspace]=useState("");
  const modelHost=state?.accounts.includes(modelWorkspace) ? modelWorkspace : state?.accounts[0];
  const [model,setModel]=useState("");
  const [busy,setBusy]=useState("");
  const login=useRef(false);
  const confirm=useRef<HTMLDialogElement>(null);
  const [error,setError]=useState("");
  const host=state?.accounts.includes(workspace) ? workspace : state?.accounts[0];
  function select(value:string) {
    setWorkspace(value);
    setService("");
  }
  async function run(action:string,task:()=>Promise<void>) {
    setBusy(action);
    setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally { login.current=false;setBusy(""); }
  }
  function change(input:ConnectionAction) {
    const accounts=input.action==="model" || input.action==="removeModel" || input.action==="login";
    if (accounts) lock(true);
    void run(input.action,async()=>{
      login.current=input.action==="login";
      try { setState(await api.connections(input)); }
      catch (reason) {
        // Service consent can invalidate registrations before the browser returns.
        if (login.current) {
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
  useEffect(()=>{
    change({action:"read"});
    return ()=>{if (login.current) void api.connections({action:"cancel"}).catch(()=>{});};
  },[api]);
  return <div className="connection-settings">
    {error && <p role="alert">{error}</p>}
    {busy && <div role="status">{t("接続を処理中…")}
      {busy==="login" && <button type="button" onClick={()=>void api.connections({action:"cancel"}).catch(e=>setError(requestError(e)))}>{t("キャンセル")}</button>}
    </div>}
    <fieldset disabled={disabled || !!busy}>
      <SettingsSection title={<span className="mcp-toolbar">{t("MCP サーバー")}
        <button type="button" className="mcp-add" onClick={()=>setEditing("new")}><Plus aria-hidden/>{t("サーバーを追加")}</button>
      </span>} description={t("チャットと Bot のオートメーションで接続します。自動実行では読み取り専用のツールを使います。stdio は接続時にコマンドを実行するため、信頼できる設定だけを有効にしてください。")}>
        {state && !state.servers.length && <small>{t("MCP サーバーは未登録です。")}</small>}
        {state?.servers.map(row=><div className="mcp-managed" data-unity={row.source==="Unity" || undefined} key={row.id}>
          <ServerInfo name={row.name} stdio={row.source!=="Unity" && row.type==="stdio"}
            endpoint={row.source==="Unity" ? row.host : row.endpoint}/>
          <div className="mcp-actions">
            <input type="checkbox" role="switch" aria-label={t("{0} をチャットとオートメーションで使用",serverLabel(row))}
              checked={row.enabled.includes("Pi")}
              onChange={e=>change({action:"enable",id:row.id,harness:"Pi",enabled:e.target.checked})}/>
            {row.source==="Unity" ?
              <button type="button" aria-description={t("サービスにログイン")} aria-label={t("{0} にログイン",serverLabel(row))}
                onClick={()=>change({action:"login",host:row.host,service:row.name})}><LogIn aria-hidden/></button> :
              <button type="button" aria-label={t("{0} を編集",serverLabel(row))}
                onClick={()=>setEditing(row)}><Pencil aria-hidden/></button>}
            <button type="button" aria-label={t("{0} を削除",serverLabel(row))}
              onClick={()=>{setRemoving(row);confirm.current?.showModal();}}><Trash2 aria-hidden/></button>
          </div>
          {!!state.unavailable[row.id]?.length && <small role="status">{t("前回の接続に失敗しました。次のチャットで再試行します。対象：{0}",state.unavailable[row.id].join(", "))}</small>}
        </div>)}
      </SettingsSection>
      {editing && <McpImportDialog api={api} choice={editing==="new" ? undefined : editing} saved={setState} close={()=>setEditing(undefined)}/>}
      <dialog className="settings ai-confirm" ref={confirm} aria-label={t("削除")} onClick={e=>{if (clickedBackdrop(e)) confirm.current?.close();}}>
        <h2>{t("「{0}」を Dahlia から削除しますか？",removing ? serverLabel(removing) : "")}</h2>
        {removing && removing.source!=="Unity" && <p>{t("この Mac のキーチェーンから接続設定も削除されます。")}</p>}
        <div className="actions">
          <button type="button" onClick={()=>confirm.current?.close()}>{t("キャンセル")}</button>
          <button type="button" className="disconnect" onClick={()=>{confirm.current?.close();if (removing) change({action:"remove",id:removing.id});}}>{t("削除")}</button>
        </div>
      </dialog>
      {state && <McpCandidates key={host} api={api} servers={state.servers} host={host} saved={setState}/>}
      <SettingsSection title="Databricks · Unity Gateway" description={t("モデルと MCP で同じ Databricks アカウントを使います。")}>
        <div>{host && <select aria-label={t("対象ワークスペース")} value={host} onChange={e=>select(e.target.value)}>
          {state?.accounts.map(item=><option key={item} value={item}>{state.workspaceNames?.[item] ? state.workspaceNames[item]+" · "+item : item}</option>)}</select>}
          <button type="button" onClick={openAccounts}>{t("AI アカウントを開く")}</button></div>
        {host && <>
          <div><input aria-label={t("MCP サービス名")} placeholder="catalog.schema.service" value={service} onChange={e=>setService(e.target.value)}/>
            <button type="button" disabled={!service.trim()} onClick={()=>change({action:"add",host,service:service.trim()})}>{t("サービスを直接追加")}</button></div>
          <small>{t("再ログインするとこの接続の MCP はオフになります。解除するとこの接続の MCP を削除します。")}</small>
        </>}
      </SettingsSection>
      <details className="account-advanced"><summary>{t("詳細設定")}</summary>
      {modelHost && <SettingsSection title={t("AI アカウント")}>
          <select aria-label={t("AI アカウント")} value={modelHost} onChange={e=>{setModelWorkspace(e.target.value);setModel("");}}>
            {state?.accounts.map(item=><option key={item}>{item}</option>)}</select>
          <div><input aria-label={t("モデルサービス名")} placeholder="system.ai.…" value={model} onChange={e=>setModel(e.target.value)}/>
            <button type="button" disabled={!model.trim()} onClick={()=>change({action:"model",host:modelHost,service:model.trim(),harness:"Pi"})}>{t("モデルを追加")}</button></div>
          {state?.models.filter(item=>item.host===modelHost && item.harness==="Pi").map(item=><div key={item.id}><span>{item.service}</span>
            <button type="button" onClick={()=>change({action:"removeModel",id:item.id})}>{t("削除")}</button></div>)}
      </SettingsSection>}
      {state && <SettingsSection title="Dahlia CLI" description={state.link}>
        <div><label><input type="checkbox" checked={state.linked} onChange={e=>change({action:"link",enabled:e.target.checked})}/>{t("シンボリックリンクを作成")}</label></div>
      </SettingsSection>}
      </details>
    </fieldset>
  </div>;
}
