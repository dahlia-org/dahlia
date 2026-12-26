import { useEffect, useRef, useState } from "react";
import { Check, ChevronDown, ChevronRight, Ellipsis, LogIn, LogOut, Plus, RefreshCw, X } from "lucide-react";
import type { AccountRequests, ConnectionRequests } from "../../contract/connections";
import { subscriptions, type Subscription, type SubscriptionRequests } from "../../contract/assistant";
import { workspaceAddressHost } from "../../contract/gateway";
import type { RequestClient } from "../../contract/request";
import { requestError, translate as t } from "../language";
import { clickedBackdrop } from "../dialog-backdrop";
import { useComposerPopover } from "../chat/useComposerPopover";
import "./ai-accounts.css";

type Props={
  api:RequestClient<AccountRequests & ConnectionRequests & SubscriptionRequests>;
  disabled:boolean;
  lock:(busy:boolean)=>void;
  prepared:()=>void;
  reload:()=>void;
};
type Account=Subscription|"Databricks";
type Run=(account:Account,host?:string,action?:"login"|"sync"|"logout")=>void;

function AccountRow({account,host,run}:{account:Account;host?:string;run:Run}) {
  const {button,popup,close}=useComposerPopover(undefined,"end");
  const confirm=useRef<HTMLDialogElement>(null);
  const name=account==="Databricks" ? account : subscriptions[account];
  const label=host ?? name;
  return <div className="ai-row">
    <i className="ai-logo" data-provider={account} aria-hidden/>
    <div className="ai-identity"><strong>{name}</strong>{host && <bdi>{host}</bdi>}</div>
    <small className="ai-connected"><Check aria-hidden/>{t("接続済み")}</small>
    <button type="button" className="quiet ai-more" {...button} aria-label={t("{0} のアカウント操作",label)}>
      <Ellipsis aria-hidden/>
    </button>
    <div {...popup} className="ai-menu" aria-label={t("{0} のアカウント操作",label)}>
      {host && <button type="button" onClick={()=>{close();run(account,host,"sync");}}><RefreshCw aria-hidden/>{t("モデルを更新")}</button>}
      <button type="button" onClick={()=>{close();run(account,host);}}><LogIn aria-hidden/>{t("再ログイン")}</button>
      <button type="button" className="disconnect" onClick={()=>{close();confirm.current?.showModal();}}><LogOut aria-hidden/>{t("接続を解除")}</button>
    </div>
    <DisconnectDialog dialog={confirm} label={label} workspace={!!host} disconnect={()=>run(account,host,"logout")}/>
  </div>;
}

export function DisconnectDialog({dialog:confirm,label,workspace,disconnect}:{
  dialog:React.RefObject<HTMLDialogElement|null>;label:string;workspace:boolean;disconnect:()=>void;
}) {
  return <dialog className="settings ai-confirm" ref={confirm} aria-label={t("接続を解除")} onClick={event=>{if (clickedBackdrop(event)) confirm.current?.close();}}>
      <h2>{t("{0} の接続を解除しますか？",label)}</h2>
      <p>{t(workspace ? "このワークスペースのモデルと MCP の登録も解除されます。会話履歴は残ります。" : "このアカウントのモデルは利用できなくなります。会話履歴は残ります。")}</p>
      <div className="actions">
        <button type="button" onClick={()=>confirm.current?.close()}>{t("キャンセル")}</button>
        <button type="button" className="disconnect" onClick={()=>{confirm.current?.close();disconnect();}}>{t("接続を解除")}</button>
      </div>
    </dialog>;
}

export function AIAccounts({api,disabled,lock,prepared,reload}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [connected,setConnected]=useState<Subscription[]>([]);
  const [hosts,setHosts]=useState<string[]>([]);
  const [loading,setLoading]=useState(true);
  const [address,setAddress]=useState("");
  const [addressError,setAddressError]=useState("");
  const [adding,add]=useState(false);
  const [phase,setPhase]=useState("");
  const [failure,setFailure]=useState<{message:string;retry:()=>void}>();
  const [revision,refresh]=useState(0);
  useEffect(()=>{
    let active=true;
    void Promise.allSettled([api.signedIn({}),api.connections({action:"read"})]).then(([plans,workspaces])=>{
      if (!active) return;
      if (plans.status==="fulfilled") setConnected(plans.value);
      if (workspaces.status==="fulfilled") setHosts(workspaces.value.accounts);
      setLoading(false);
      const error=[plans,workspaces].find(result=>result.status==="rejected");
      if (error) setFailure({message:requestError(error.reason),retry:()=>{setFailure(undefined);refresh(n=>n+1);}});
    });
    return ()=>{active=false;};
  },[api,revision]);

  const pending=useRef<AbortController|null>(null);
  useEffect(()=>()=>pending.current?.abort(),[]);
  async function run(account:Account,host?:string,action:"login"|"sync"|"logout"="login",onboarding=action==="login" && !host) {
    if (phase) return;
    const controller=new AbortController();
    pending.current=action==="logout" ? null : controller;
    lock(true);
    setFailure(undefined);
    let retry=()=>void run(account,host,action,onboarding);
    try {
      let workspace=host ?? "";
      if (!host && account==="Databricks") {
        try {
          workspace=workspaceAddressHost(address);
          if (hosts.includes(workspace)) throw new Error("登録済みです。接続を更新するには再ログインしてください。");
        } catch (error) { setAddressError(requestError(error)); return; }
        retry=()=>void run(account,workspace,"login",onboarding);
      }
      dialog.current?.close();
      if (action!=="logout") {
        setPhase(t("初回セットアップ中…"));
        controller.signal.onabort=()=>void api.cancelAccount({}).catch(()=>{});
        await api.prepareAccount({});
        prepared();
        controller.signal.throwIfAborted();
        controller.signal.onabort=()=>void (account==="Databricks" ? api.connections({action:"cancel"}) : api.cancelSignIn({})).catch(()=>{});
      }
      if (action==="login") setPhase(t("ブラウザで認証してください。"));
      if (action==="logout") {
        setPhase(t("接続を処理中…"));
        if (account==="Databricks") await api.connections({action:"logout",host:workspace});
        else await api.signOut({provider:account});
      } else if (account==="Databricks") {
        if (action==="login") await api.connections({action:"login",host:workspace});
        controller.signal.throwIfAborted();
        retry=()=>void run(account,workspace,"sync",onboarding);
        setPhase(t("モデルを取得中…"));
        await api.connections({action:"syncModels",host:workspace,onboarding});
        add(false);
        setAddress("");
      } else {
        await api.signIn({provider:account});
      }
      reload();
    } catch (error) {
      if (!controller.signal.aborted) setFailure({message:requestError(error),retry});
    } finally {
      pending.current=null;
      setPhase("");
      lock(false);
      refresh(n=>n+1);
    }
  }

  const hasAccounts=!!(connected.length || hosts.length);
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
      <button type="button" className="primary" disabled={!address.trim()} onClick={()=>void run("Databricks")}>{t("ログイン")}</button>
      {addressError && <small role="alert">{addressError}</small>}
    </div>}
  </div>;
  return <div className="ai-accounts" data-setting="providers.accounts">
    <fieldset disabled={disabled || !!phase || loading}>
      <div className="ai-heading">
        <h2>{t(hasAccounts ? "接続済みのアカウント" : "AI アカウントを追加")}</h2>
        {hasAccounts && <button type="button" className="primary" aria-haspopup="dialog"
          onClick={()=>{add(false);setAddress("");setAddressError("");dialog.current?.showModal();}}><Plus aria-hidden/>{t("アカウントを追加")}</button>}
      </div>
      {loading ? <small>{t("読み込み中…")}</small> : hasAccounts ? <>
        <div className="ai-list">
          {connected.map(account=><AccountRow key={account} account={account} run={run}/>)}
          {hosts.map(host=><AccountRow key={host} account="Databricks" host={host} run={run}/>)}
        </div>
        <dialog ref={dialog} className="settings ai-add" aria-label={t("AI アカウントを追加")}
          onClick={event=>{if (clickedBackdrop(event)) dialog.current?.close();}}>
          <div className="ai-heading"><h2>{t("AI アカウントを追加")}</h2>
            <button type="button" className="quiet ai-more" aria-label={t("閉じる")} onClick={()=>dialog.current?.close()}><X aria-hidden/></button>
          </div>
          {choices}
        </dialog>
      </> : choices}
    </fieldset>
    {phase && <div role="status">{phase}
      {pending.current && <button type="button" onClick={()=>pending.current?.abort()}>{t("キャンセル")}</button>}
    </div>}
    {failure && <div role="alert">{failure.message} <button type="button" onClick={failure.retry}>{t("再試行")}</button></div>}
  </div>;
}
