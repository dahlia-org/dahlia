import { useEffect, useRef, useState } from "react";
import { Boxes, KeyRound, ChevronDown, ChevronRight, Ellipsis, LogIn, LogOut, Pencil, Plus, RefreshCw, X } from "lucide-react";
import type { ConnectionRequests } from "../../contract/connections";
import { subscriptions, type ModelKeyProvider, type Subscription, type SubscriptionRequests } from "../../contract/assistant";
import { checkedWorkspaceName, defaultWorkspaceName, type Gateway, workspaceAddressHost } from "../../contract/gateway";
import type { RequestClient } from "../../contract/request";
import { requestError, translate as t } from "../language";
import { clickedBackdrop } from "../dialog-backdrop";
import { useComposerPopover } from "../chat/useComposerPopover";
import { duplicateWorkspaceLabels } from "../../contract/model-visibility";
import { accountID } from "../chat/chat-model-options";
import { ModelVisibilitySettings, type ModelSettings } from "./ModelVisibilitySettings";
import { ModelKeys } from "./ModelKeys";
import "./ai-accounts.css";

type Props={
  api:RequestClient<ConnectionRequests & SubscriptionRequests>;
  models:ModelSettings;
  gateways:Gateway[];
  gatewayLoading:boolean;
  keys:ModelKeyProvider[];
  keysDisabled:boolean;
  keyChanged:(provider:string,saved:boolean)=>void;
  accountError:string;
  disabled:boolean;
  lock:(busy:boolean)=>void;
  saveKey:(task:()=>Promise<void>)=>Promise<void>;
  reload:()=>void;
};
type Account=Subscription|"Databricks";
type Run=(account:Account,host?:string,action?:"login"|"sync"|"logout")=>void;

function AccountDetails({account,host,run,workspaceName,rename}:{account:Account;host?:string;run:Run;workspaceName?:string;rename?:()=>void}) {
  const {button,popup,close}=useComposerPopover(undefined,"end");
  const confirm=useRef<HTMLDialogElement>(null);
  const name=account==="Databricks" ? account : subscriptions[account];
  const label=host ?? name;
  return <div className="ai-row">
    <div className="ai-identity"><strong>{name}{host && <> · <bdi>{workspaceName ?? defaultWorkspaceName(host)}</bdi></>}</strong>{host && <bdi>{host}</bdi>}</div>
    <button type="button" className="quiet ai-more" {...button} aria-label={t("{0} のアカウント操作",label)}>
      <Ellipsis aria-hidden/>
    </button>
    <div {...popup} className="ai-menu" aria-label={t("{0} のアカウント操作",label)}>
      {rename && <button type="button" onClick={()=>{close();rename();}}><Pencil aria-hidden/>{t("ワークスペース名を変更")}</button>}
      {host && <button type="button" onClick={()=>{close();run(account,host,"sync");}}><RefreshCw aria-hidden/>{t("モデルを更新")}</button>}
      <button type="button" onClick={()=>{close();run(account,host);}}><LogIn aria-hidden/>{t("再ログイン")}</button>
      <button type="button" className="disconnect" onClick={()=>{close();confirm.current?.showModal();}}><LogOut aria-hidden/>{t("接続を解除")}</button>
    </div>
    <DisconnectDialog dialog={confirm} label={label} workspace={!!host} disconnect={()=>run(account,host,"logout")}/>
  </div>;
}

export function DisconnectDialog({dialog:confirm,label,tools,workspace,disconnect}:{
  dialog:React.RefObject<HTMLDialogElement|null>;label:string;tools?:boolean;workspace?:boolean;disconnect:()=>void;
}) {
  return <dialog className="settings ai-confirm" ref={confirm} aria-label={t("接続を解除")} onClick={event=>{if (clickedBackdrop(event)) confirm.current?.close();}}>
      <h2>{t("{0} の接続を解除しますか？",label)}</h2>
      <p>{t(tools ? "この接続の MCP サーバーを削除します。AI アカウントは残ります。" : workspace ?
        "この接続のモデル、コネクタ、事前審査、保存場所の設定を解除します。会話履歴と保存済みのファイルは残ります。" :
        "このアカウントのモデルは利用できなくなります。会話履歴は残ります。")}</p>
      <div className="actions">
        <button type="button" onClick={()=>confirm.current?.close()}>{t("キャンセル")}</button>
        <button type="button" className="disconnect" onClick={()=>{confirm.current?.close();disconnect();}}>{t("接続を解除")}</button>
      </div>
    </dialog>;
}

function RenameWorkspace({host,initial,save}:{host:string;initial:string;save:(value:string)=>Promise<void>}) {
  const [name,setName]=useState(initial);
  const [error,fail]=useState("");
  async function submit() {
    try { await save(name); }
    catch (reason) { fail(requestError(reason)); }
  }
  return <div className="ai-address">
    <bdi>{host}</bdi>
    <label>{t("ワークスペース名")}
      <input autoFocus value={name} maxLength={64} placeholder={defaultWorkspaceName(host)} spellCheck={false}
        onChange={event=>{setName(event.target.value);fail("");}} onKeyDown={event=>{
          if (event.key==="Enter" && !event.nativeEvent.isComposing) {event.preventDefault();void submit();}
        }}/>
    </label>
    <button type="button" className="primary" onClick={()=>void submit()}>{t("保存")}</button>
    {error && <small role="alert">{error}</small>}
  </div>;
}

export function AIAccounts({api,disabled,lock,saveKey,reload,models,gateways,gatewayLoading,keys,keysDisabled,keyChanged,accountError}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [selected,select]=useState("");
  const [connected,setConnected]=useState<Subscription[]>([]);
  const [hosts,setHosts]=useState<string[]>([]);
  const [names,setNames]=useState<Record<string,string>>({});
  const [picking,setPicking]=useState(false);
  const [editing,edit]=useState<string>();
  const [name,setName]=useState("");
  const [reading,setReading]=useState(true);
  const [loading,setLoading]=useState(true);
  useEffect(()=>{
    if (!reading && !models.loading && !gatewayLoading) setLoading(false);
  },[reading,models.loading,gatewayLoading]);
  const [address,setAddress]=useState("");
  const [addressError,setAddressError]=useState("");
  const [adding,add]=useState(false);
  const [phase,setPhase]=useState("");
  const [failure,setFailure]=useState<{message:string;retry:()=>void}>();
  const [readError,setReadError]=useState("");
  const [revision,refresh]=useState(0);
  useEffect(()=>{
    let active=true;
    void Promise.allSettled([api.signedIn({}),api.connections({action:"read"})]).then(([plans,workspaces])=>{
      if (!active) return;
      setConnected(plans.status==="fulfilled" ? plans.value : []);
      setHosts(workspaces.status==="fulfilled" ? workspaces.value.accounts : []);
      setNames(workspaces.status==="fulfilled" ? workspaces.value.workspaceNames ?? {} : {});
      setReading(false);
      const error=[plans,workspaces].find(result=>result.status==="rejected");
      setReadError(error ? requestError(error.reason) : "");
    });
    return ()=>{active=false;};
  },[api,revision]);

  function reloadAccounts() {
    setReading(true);
    setLoading(true);
    setReadError("");
    refresh(n=>n+1);
    reload();
  }

  const pending=useRef<AbortController|null>(null);
  useEffect(()=>()=>pending.current?.abort(),[]);
  async function run(account:Account,host?:string,action:"login"|"sync"|"logout"="login",workspaceName?:string) {
    if (phase) return;
    const controller=new AbortController();
    pending.current=action==="logout" ? null : controller;
    lock(true);
    setFailure(undefined);
    let retry=()=>void run(account,host,action,workspaceName);
    let started=false;
    try {
      let workspace=host ?? "";
      if (!host && account==="Databricks") {
        try {
          workspace=workspaceAddressHost(address);
          workspaceName=checkedWorkspaceName(name);
          if (hosts.includes(workspace)) throw new Error("登録済みです。接続を更新するには再ログインしてください。");
        } catch (error) { setAddressError(requestError(error)); return; }
        retry=()=>void run(account,workspace,"login",workspaceName);
      }
      dialog.current?.close();
      started=true;
      if (action!=="logout") {
        controller.signal.onabort=()=>void (account==="Databricks" ? api.connections({action:"cancel"}) : api.cancelSignIn({})).catch(()=>{});
      }
      if (action==="login") setPhase(t("ブラウザで認証してください。"));
      if (action==="logout") {
        setPhase(t("接続を処理中…"));
        if (account==="Databricks") await api.connections({action:"logout",host:workspace});
        else await api.signOut({provider:account});
      } else if (account==="Databricks") {
        if (action==="login") await api.connections({action:"login",host:workspace,workspaceName});
        controller.signal.throwIfAborted();
        retry=()=>void run(account,workspace,"sync");
        setPhase(t("モデルを取得中…"));
        await api.connections({action:"syncModels",host:workspace});
        select("unity:"+workspace);
        add(false);
        setAddress("");
        setName("");
      } else {
        await api.signIn({provider:account});
        select("provider:"+account);
      }
    } catch (error) {
      if (!controller.signal.aborted) setFailure({message:requestError(error),retry});
    } finally {
      pending.current=null;
      setPhase("");
      lock(false);
      if (started) reloadAccounts();
    }
  }

  function show(host?:string) {
    setPicking(true);
    edit(host);
    add(false);
    setAddress("");
    setName("");
    setAddressError("");
    dialog.current?.showModal();
  }
  let placeholder="";
  try { placeholder=defaultWorkspaceName(workspaceAddressHost(address)); }
  catch { /* Show the URL error on login. */ }
  const nameField=<label>{t("ワークスペース名")}
    <input value={name} maxLength={64} placeholder={placeholder} spellCheck={false}
      onChange={event=>{setName(event.target.value);setAddressError("");}} onKeyDown={event=>{
        if (event.key!=="Enter" || event.nativeEvent.isComposing) return;
        event.preventDefault();
        if (address.trim()) void run("Databricks");
      }}/>
  </label>;
  const title=t(editing ? "ワークスペース名を変更" : "AI アカウントを追加");
  const accounts=new Map<string,{label:string;account?:Account;host?:string;keyProvider?:string}>();
  for (const account of connected) accounts.set("provider:"+account,{label:subscriptions[account],account});
  for (const host of hosts) accounts.set("unity:"+host,{label:names[host] ?? defaultWorkspaceName(host),host,account:"Databricks"});
  for (const {provider,saved} of keys) {
    if (!saved) continue;
    const id="provider:"+provider;
    accounts.set(id,{label:provider,...accounts.get(id),keyProvider:provider});
  }
  for (const {host,managed} of gateways) {
    if (!managed) accounts.set("provider:"+host,{label:host});
  }
  const duplicates=duplicateWorkspaceLabels(new Map([...accounts].map(([id,item])=>[id,item.label])));
  const active=accounts.has(selected) ? selected : accounts.keys().next().value;
  const current=active && accounts.get(active);

  function onKeyChanged(provider:string,saved:boolean) {
    dialog.current?.close();
    select("provider:"+provider);
    keyChanged(provider,saved);
  }
  const choices=<div className="ai-list">
    {(Object.keys(subscriptions) as Subscription[]).map(account=>
      <button key={account} type="button" className="ai-row" disabled={connected.includes(account)} onClick={()=>void run(account)}>
        <i className="ai-logo" data-provider={account} aria-hidden/>
        <strong>{subscriptions[account]}</strong>
        {connected.includes(account) ? <small>{t("接続済み")}</small> : <ChevronRight aria-hidden/>}
      </button>)}
    <button type="button" className="ai-row" aria-expanded={adding} onClick={()=>add(!adding)}>
      <i className="ai-logo" data-provider="Databricks" aria-hidden/>
      <strong>Databricks</strong>{adding ? <ChevronDown aria-hidden/> : <ChevronRight aria-hidden/>}
    </button>
    {adding && <div className="ai-address">
      <label>{t("ワークスペース URL")}
        <input autoFocus placeholder="https://…cloud.databricks.com" value={address} spellCheck={false}
          aria-invalid={!!addressError} onChange={event=>{setAddress(event.target.value);setAddressError("");}} onKeyDown={event=>{
            if (event.key==="Enter" && !event.nativeEvent.isComposing) {
              event.preventDefault();
              if (address.trim()) void run("Databricks");
            }
          }}/>
      </label>
      {nameField}
      <button type="button" className="primary" disabled={!address.trim()} onClick={()=>void run("Databricks")}>{t("ログイン")}</button>
      {addressError && <small role="alert">{addressError}</small>}
    </div>}
    {keys.some(item=>!item.saved) && <ModelKeys api={api} providers={keys} modal={!!current} disabled={disabled || keysDisabled} saveKey={saveKey} changed={onKeyChanged}/>}
  </div>;
  return <div className="ai-accounts" data-setting="providers.accounts" aria-busy={loading}>
    <fieldset disabled={disabled || !!phase || loading}>
      <div className="ai-heading">
        <h2>{t(loading ? "AI アカウント" : current ? "接続済みのアカウント" : "AI アカウントを追加")}</h2>
        {!loading && current && <button type="button" className="primary" aria-haspopup="dialog"
          onClick={()=>show()}><Plus aria-hidden/>{t("アカウントを追加")}</button>}
      </div>
      {loading ? <small>{t("読み込み中…")}</small> : current ? <>
        <div className="ai-split">
          <div className="ai-picker" role="group" aria-label={t("AI アカウント")}>
            {[...accounts].map(([id,{label,account,host,keyProvider}])=>
              <button key={id} type="button" className="quiet" aria-pressed={id===active} onClick={()=>select(id)}>
                {account ? <i className="ai-logo" data-provider={account} aria-hidden/> : keyProvider ? <KeyRound aria-hidden/> : <Boxes aria-hidden/>}
                <span><strong>{label}</strong><small>{host && duplicates.has(id) ? host : keyProvider ? t("API キー") : t("接続済み")}</small></span>
              </button>)}
          </div>
          <div className="ai-panel details" key={active}>
            {current.account ? <AccountDetails account={current.account} host={current.host} run={run}
              workspaceName={current.label} rename={current.host ? ()=>show(current.host) : undefined}/> : <strong>{current.label}</strong>}
            {current.keyProvider && <ModelKeys api={api} providers={keys} provider={current.keyProvider} disabled={disabled || keysDisabled} saveKey={saveKey} changed={onKeyChanged}/>}
            <ModelVisibilitySettings {...models} disabled={disabled} catalog={models.catalog.filter(item=>accountID(item)===active)}/>
          </div>
        </div>
        <dialog ref={dialog} closedby={disabled ? "none" : undefined} className="settings ai-add" aria-label={title} onClose={()=>{if (!dialog.current?.open) { edit(undefined);setPicking(false); }}}
          onCancel={event=>{if (disabled) event.preventDefault();}}
          onClick={event=>{if (!disabled && clickedBackdrop(event)) dialog.current?.close();}}>
          <div className="ai-heading"><h2>{title}</h2>
            <button type="button" className="quiet ai-more" aria-label={t("閉じる")} onClick={()=>dialog.current?.close()}><X aria-hidden/></button>
          </div>
          {editing ? <RenameWorkspace key={editing} host={editing} initial={names[editing] ?? ""} save={async value=>{
            if (disabled) return;
            const workspaceName=checkedWorkspaceName(value);
            lock(true);
            try {
              const result=await api.connections({action:"rename",host:editing,workspaceName});
              setNames(result.workspaceNames ?? {});
              dialog.current?.close();
              reload();
            } finally { lock(false); }
          }}/> : picking && choices}
        </dialog>
      </> : choices}
    </fieldset>
    {phase && <div role="status">{phase}
      {pending.current && <button type="button" onClick={()=>pending.current?.abort()}>{t("キャンセル")}</button>}
    </div>}
    {(readError || accountError) && <div role="alert">{readError || accountError}
      <button type="button" disabled={disabled || loading} onClick={reloadAccounts}>{t("再試行")}</button>
    </div>}
    {failure && <div role="alert">{failure.message} <button type="button" disabled={disabled || loading} onClick={failure.retry}>{t("再試行")}</button></div>}
  </div>;
}
