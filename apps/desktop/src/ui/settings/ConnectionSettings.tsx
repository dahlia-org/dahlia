import { useEffect, useRef, useState } from "react";
import type { Candidate, ConnectionAction, ConnectionRequests, Source } from "../../contract/connections";
import { workspaceAddressHost } from "../../contract/gateway";
import type { RequestClient } from "../../contract/request";
import { requestError, translate as t } from "../language";
import { SettingsSection } from "./SettingRow";
import { DisconnectDialog } from "./AIAccounts";
import "./connections.css";

export function ConnectionSettings({api,reload,disabled,lock}:{disabled:boolean;lock:(active:boolean)=>void;api:RequestClient<ConnectionRequests>;reload:()=>void}) {
  const [state,setState]=useState<ConnectionRequests["connections"]["response"]>();
  const [address,setAddress]=useState("");
  const [workspace,setWorkspace]=useState("");
  const [service,setService]=useState("");
  const [modelWorkspace,setModelWorkspace]=useState("");
  const modelHost=state?.accounts.includes(modelWorkspace) ? modelWorkspace : state?.accounts[0];
  const [model,setModel]=useState("");
  const [catalog,setCatalog]=useState<string[]>();
  const [candidates,setCandidates]=useState<Candidate[]>();
  const [busy,setBusy]=useState("");
  const login=useRef(false);
  const confirm=useRef<HTMLDialogElement>(null);
  const [error,setError]=useState("");
  const host=state?.toolAccounts.includes(workspace) ? workspace : state?.toolAccounts[0];
  function select(value:string) {
    setWorkspace(value);
    setCatalog(undefined);
    setService("");
    setModel("");
  }
  async function run(action:string,task:()=>Promise<void>) {
    setBusy(action);
    setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally { login.current=false;setBusy(""); }
  }
  function change(input:ConnectionAction) {
    const accounts=input.action==="model" || input.action==="removeModel" || input.action==="logout" || input.action==="login";
    if (accounts) lock(true);
    void run(input.action,async()=>{
      if (input.action==="login") input={...input,host:workspaceAddressHost(input.host)};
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
      if (input.action==="logout") select("");
      if (input.action==="login" && !input.service) { select(input.host);setAddress(""); }
      if (accounts) reload();
      if (input.action==="add") setService("");
      if (input.action==="model") setModel("");
    }).finally(()=>{if (accounts) lock(false);});
  }
  useEffect(()=>{
    change({action:"read"});
    return ()=>{if (login.current) void api.connections({action:"cancel"}).catch(()=>{});};
  },[api]);
  function scan(source:Source) {
    void run("scan",async()=>setCandidates(await api.importCandidates({source})));
  }
  return <div className="connection-settings">
    {error && <p role="alert">{error}</p>}
    {busy && <div role="status">{t("接続を処理中…")}
      {busy==="login" && <button type="button" onClick={()=>void api.connections({action:"cancel"}).catch(e=>setError(requestError(e)))}>{t("キャンセル")}</button>}
    </div>}
    <fieldset disabled={disabled || !!busy}>
      <SettingsSection title="Databricks" description={t("MCP 用にログインします。同じワークスペースでも AI アカウントとは別の認証情報を使います。")}>
        <div><input aria-label={t("ワークスペース URL")} list="ai-workspaces" placeholder="https://…cloud.databricks.com" value={address} onChange={e=>setAddress(e.target.value)}/>
          <datalist id="ai-workspaces">{state?.accounts.filter(item=>!state.toolAccounts.includes(item)).map(item=><option key={item} value={`https://${item}`}/>)}</datalist>
          <button type="button" disabled={!address.trim()} onClick={()=>change({action:"login",tools:true,host:address})}>{t("ログイン")}</button></div>
        {host && <>
          <div><select aria-label={t("対象ワークスペース")} value={host} onChange={e=>select(e.target.value)}>
            {state?.toolAccounts.map(item=><option key={item}>{item}</option>)}</select>
            <button type="button" onClick={()=>change({action:"login",tools:true,host})}>{t("再ログイン")}</button>
            <button type="button" onClick={()=>confirm.current?.showModal()}>{t("接続を解除")}</button></div>
          <DisconnectDialog dialog={confirm} label={host} tools disconnect={()=>change({action:"logout",tools:true,host})}/>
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
      {host && <SettingsSection title={host}>
          <div><input aria-label={t("MCP サービス名")} list="unity-mcp" placeholder="catalog.schema.service" value={service} onChange={e=>setService(e.target.value)}/>
            <datalist id="unity-mcp">{catalog?.map(name=><option key={name} value={name}/>)}</datalist>
            <button type="button" onClick={()=>void run("discover",async()=>setCatalog(await api.discoverMcp({host})))}>{t("MCP を検索")}</button>
            <button type="button" disabled={!service.trim()} onClick={()=>change({action:"add",host,service:service.trim()})}>{t("MCP を追加")}</button></div>
          {catalog && <div>{catalog.length ? catalog.map(name=><button type="button" key={name} onClick={()=>setService(name)}>{name}</button>) : t("候補がありません。")}</div>}
      </SettingsSection>}
      <SettingsSection title={t("MCP 設定をコピー")} description={t("ユーザー設定の stdio と HTTP が対象です。コピー後は元の設定と同期しません。")}>
        <div><button type="button" onClick={()=>scan("Codex")}>Codex · config.toml</button>
          <button type="button" onClick={()=>scan("Claude")}>Claude Code · .claude.json</button></div>
        {candidates?.length===0 && <small>{t("候補がありません。")}</small>}
        {candidates?.map(({name,source,endpoint,digest})=><div key={digest}>
          <span>{name}<small>{source} · {endpoint}</small></span>
          <button type="button" disabled={state?.servers.some(item=>item.source===source && item.name===name)}
            onClick={()=>change({action:"import",source,digest})}>{t("コピー")}</button></div>)}
      </SettingsSection>
      <SettingsSection title={t("MCP サーバー")} description={t("チャットと Bot のオートメーションで接続します。自動実行では読み取り専用のツールを使います。stdio は接続時にコマンドを実行するため、信頼できる設定だけを有効にしてください。")}>
        {!state?.servers.length && <small>{t("MCP サーバーは未登録です。")}</small>}
        {state?.servers.map(row=><div key={row.id}>
          <span>{row.name}<small>{row.source} · {row.source==="Unity" ? row.host : row.endpoint}</small>
            {!!state.unavailable[row.id]?.length && <small role="status">{t("前回の接続に失敗しました。次のチャットで再試行します。対象：{0}",state.unavailable[row.id].join(", "))}</small>}
          </span>
          <label><input type="checkbox" checked={row.enabled.includes("Pi")}
            onChange={e=>change({action:"enable",id:row.id,harness:"Pi",enabled:e.target.checked})}/>{t("チャットとオートメーションで使用")}</label>
          {row.source==="Unity" && <button type="button" onClick={()=>change({action:"login",tools:true,host:row.host,service:row.name})}>{t("サービスにログイン")}</button>}
          <button type="button" onClick={()=>change({action:"remove",id:row.id})}>{t("削除")}</button>
        </div>)}
      </SettingsSection>
      {state && <SettingsSection title="Dahlia CLI" description={state.link}>
        <div><label><input type="checkbox" checked={state.linked} onChange={e=>change({action:"link",enabled:e.target.checked})}/>{t("シンボリックリンクを作成")}</label></div>
      </SettingsSection>}
      </details>
    </fieldset>
  </div>;
}
