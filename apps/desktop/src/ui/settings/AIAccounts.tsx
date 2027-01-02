import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { Boxes, ChevronDown, ChevronRight, Ellipsis, KeyRound, LogIn, LogOut, Pencil, Plus, RefreshCw, X } from "@lucide/solid";
import { Popover } from "../../../lib/components/ui/popover";
import { subscriptions, type ModelKeyProvider, type Subscription, type SubscriptionRequests } from "../../contract/assistant";
import type { ConnectionRequests } from "../../contract/connections";
import { checkedWorkspaceName, defaultWorkspaceName, workspaceAddressHost, type Gateway, type GatewayRequests } from "../../contract/gateway";
import { duplicateWorkspaceLabels } from "../../contract/model-visibility";
import type { RequestClient } from "../../contract/request";
import { accountID } from "../chat/chat-model-options";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import { ModelKeys } from "./ModelKeys";
import { ModelVisibilitySettings, type ModelSettings } from "./ModelVisibilitySettings";
import { providerAccounts, type Account } from "./provider-accounts";
import "./ai-accounts.css";

type Props=ModelSettings & {
  api:RequestClient<SubscriptionRequests & Pick<ConnectionRequests,"connections"> & Pick<GatewayRequests,"gateways">>;
  keys:ModelKeyProvider[];keysDisabled:boolean;disabled:boolean;
  lock:(value:boolean)=>void;changed:()=>void;
};
type Action="login"|"logout"|"sync";
type Login={account:Account;host?:string;action:Action;workspaceName?:string};

function AccountDetails(props:{account:Account;host?:string;name:string;rename:()=>void;run:(input:Login)=>void}) {
  const t=createTranslator();
  let confirm!:HTMLDialogElement;
  const label=()=>props.host ?? props.name;
  const run=(action:Action)=>props.run({account:props.account,host:props.host,action});
  return <div class="ai-row">
    <div class="ai-identity"><strong>{props.host && "Databricks · "}<bdi>{props.name}</bdi></strong>
      <Show when={props.host}><bdi>{props.host}</bdi></Show></div>
    <Popover menu triggerClass="quiet ai-more" trigger={<Ellipsis/>} align="end" class="ai-menu" label={t("{0} のアカウント操作",label())}>
      {close=><>
        <Show when={props.host}>
          <button type="button" role="menuitem" onClick={()=>{close();props.rename();}}><Pencil/>{t("ワークスペース名を変更")}</button>
          <button type="button" role="menuitem" onClick={()=>{close();run("sync");}}><RefreshCw/>{t("モデルを更新")}</button>
        </Show>
        <button type="button" role="menuitem" onClick={()=>{close();run("login");}}><LogIn/>{t("再ログイン")}</button>
        <button type="button" role="menuitem" class="disconnect" onClick={()=>{close();confirm.showModal();}}><LogOut/>{t("接続を解除")}</button>
      </>}
    </Popover>
    <dialog class="settings ai-confirm" ref={confirm} aria-label={t("接続を解除")} onClick={event=>{if (clickedBackdrop(event)) confirm.close();}}>
      <h2>{t("{0} の接続を解除しますか？",label())}</h2>
      <p>{t(props.host ?
        "この接続のモデル、MCP サーバー、コネクタ、事前審査、保存場所の設定を解除します。会話履歴と保存済みのファイルは残ります。" :
        "このアカウントのモデルは利用できなくなります。会話履歴は残ります。")}</p>
      <div class="actions">
        <button type="button" onClick={()=>confirm.close()}>{t("キャンセル")}</button>
        <button type="button" class="disconnect" onClick={()=>{confirm.close();run("logout");}}>{t("接続を解除")}</button>
      </div>
    </dialog>
  </div>;
}

export function AIAccounts(props:Props) {
  const t=createTranslator();
  const {api,lock}=props;
  const [selected,select]=createSignal("");
  const [plans,setPlans]=createSignal<Subscription[]>([]);
  const [hosts,setHosts]=createSignal<string[]>([]);
  const [names,setNames]=createSignal<Record<string,string>>({});
  const [gateways,setGateways]=createSignal<Gateway[]>([]);
  const [reading,setReading]=createSignal(true);
  const [readError,readFailed]=createSignal("");
  const [phase,setPhase]=createSignal("");
  const [failure,fail]=createSignal<{message:string;retry:Login}>();
  const [picking,pick]=createSignal(false);
  const [editing,edit]=createSignal("");
  const [adding,add]=createSignal(false);
  const [address,setAddress]=createSignal("");
  const [name,setName]=createSignal("");
  const [error,setError]=createSignal("");
  const [pending,authorize]=createSignal<AbortController>();
  let active=true,working=false,dialog!:HTMLDialogElement;
  const request=latestRequest();
  const accounts=createMemo(()=>providerAccounts(plans(),hosts(),names(),props.keys,gateways()));
  const duplicates=createMemo(()=>duplicateWorkspaceLabels(new Map([...accounts()].map(([id,item])=>[id,item.label]))));
  const current=createMemo(()=>accounts().has(selected()) ? selected() : accounts().keys().next().value);
  const loading=()=>reading() || props.loading && !accounts().size;
  function read() {
    setReading(true);readFailed("");
    void request.run(()=>Promise.allSettled([api.signedIn({}),api.connections({action:"read"}),api.gateways({})]),results=>{
      const [signed,connections,legacy]=results;
      if (signed.status==="fulfilled") setPlans(signed.value);
      if (connections.status==="fulfilled") {setHosts(connections.value.accounts);setNames(connections.value.workspaceNames ?? {});}
      if (legacy.status==="fulfilled") setGateways(legacy.value);
      const error=results.find(result=>result.status==="rejected");
      if (error) readFailed(requestError(error.reason));
      setReading(false);
    },reason=>{readFailed(requestError(reason));setReading(false);});
  }
  createEffect(()=>true,read);
  onCleanup(()=>{active=false;request.cancel();pending()?.abort();});
  function reload() {read();props.changed();}
  async function run(input:Login) {
    if (working || props.disabled) return;
    const {account,host,action,workspaceName}=input;
    const controller=new AbortController();
    working=true;lock(true);fail(undefined);dialog?.close();
    if (action!=="logout") {
      authorize(controller);
      controller.signal.onabort=()=>void (account==="Databricks" ? api.connections({action:"cancel"}) : api.cancelSignIn({})).catch(()=>{});
    }
    let retry=input;
    try {
      if (action==="logout") {
        setPhase(t("接続を処理中…"));
        if (account==="Databricks") await api.connections({action:"logout",host:host!});
        else await api.signOut({provider:account});
      } else if (account==="Databricks") {
        if (action==="login") {
          setPhase(t("ブラウザで認証してください。"));
          await api.connections({action:"login",host:host!,workspaceName});
        }
        controller.signal.throwIfAborted();
        retry={account,host,action:"sync"};
        setPhase(t("モデルを取得中…"));
        await api.connections({action:"syncModels",host:host!});
        select("unity:"+host);
        add(false);setAddress("");setName("");
      } else {
        setPhase(t("ブラウザで認証してください。"));
        await api.signIn({provider:account});
        select("provider:"+account);
      }
    } catch (reason) {
      if (active && !controller.signal.aborted) fail({message:requestError(reason),retry});
    } finally {
      working=false;
      if (active) {authorize(undefined);setPhase("");lock(false);reload();}
    }
  }
  function show(host="") {
    edit(host);setName(names()[host] ?? "");add(false);setAddress("");setError("");pick(true);
    dialog.showModal();
  }
  async function saveKey(provider:string,key:string|null) {
    lock(true);
    try {
      await api.changeModelKey({provider,key});
      if (active) {dialog?.close();select("provider:"+provider);reload();}
    } finally {if (active) lock(false);}
  }
  async function submit() {
    if (working || props.disabled) return;
    setError("");
    try {
      const workspaceName=checkedWorkspaceName(name());
      if (!editing()) {
        const host=workspaceAddressHost(address());
        if (hosts().includes(host)) throw Error("登録済みです。接続を更新するには再ログインしてください。");
        return void run({account:"Databricks",action:"login",host,workspaceName});
      }
      working=true;lock(true);
      try {
        const result=await api.connections({action:"rename",host:editing(),workspaceName});
        if (active) {setNames(result.workspaceNames ?? {});dialog.close();props.changed();}
      } finally {working=false;if (active) lock(false);}
    } catch (reason) {if (active) setError(requestError(reason));}
  }
  const placeholder=createMemo(()=>{
    try {return defaultWorkspaceName(editing() || workspaceAddressHost(address()));}
    catch {return "";}
  });
  function Address() {
    return <div class="ai-address" onKeyDown={event=>{
      if (event.key!=="Enter" || event.isComposing || event.keyCode===229 || !event.target.matches("input")) return;
      event.preventDefault();
      if (editing() || address().trim()) void submit();
    }}>
      <Show when={!editing()}><label>{t("ワークスペース URL")}
        <input ref={field=>queueMicrotask(()=>field.focus())} placeholder="https://…cloud.databricks.com" value={address()} spellcheck={false}
          aria-invalid={error() ? "true" : "false"} onInput={event=>{setAddress(event.currentTarget.value);setError("");}}/>
      </label></Show>
      <label>{t("ワークスペース名")}
        <input value={name()} maxlength={64} placeholder={placeholder()} spellcheck={false}
          onInput={event=>{setName(event.currentTarget.value);setError("");}}/>
      </label>
      <button type="button" class="primary" disabled={!editing() && !address().trim()} onClick={submit}>{t(editing() ? "保存" : "ログイン")}</button>
      <Show when={error()}><small role="alert">{error()}</small></Show>
    </div>;
  }
  function Choices() {
    return <div class="ai-list">
      <For each={Object.keys(subscriptions) as Subscription[]}>{account=>
        <button type="button" class="ai-row" disabled={plans().includes(account)} onClick={()=>run({account,action:"login"})}>
          <i class="ai-logo" data-provider={account} aria-hidden="true"/>
          <strong>{subscriptions[account]}</strong>
          {plans().includes(account) ? <small>{t("接続済み")}</small> : <ChevronRight aria-hidden="true"/>}
        </button>}
      </For>
      <button type="button" class="ai-row" aria-expanded={adding() ? "true" : "false"} onClick={()=>add(!adding())}>
        <i class="ai-logo" data-provider="Databricks" aria-hidden="true"/>
        <strong>Databricks</strong>{adding() ? <ChevronDown aria-hidden="true"/> : <ChevronRight aria-hidden="true"/>}
      </button>
      <Show when={adding()}><Address/></Show>
      <Show when={props.keys.some(item=>!item.saved)}><ModelKeys providers={props.keys} disabled={props.disabled || props.keysDisabled} save={saveKey}/></Show>
    </div>;
  }
  const title=()=>t(editing() ? "ワークスペース名を変更" : "AI アカウントを追加");
  return <div class="ai-accounts" data-setting="providers.accounts" aria-busy={loading() ? "true" : "false"}>
    <fieldset disabled={props.disabled || !!phase() || loading()}>
      <div class="ai-heading">
        <h2>{t(loading() ? "AI アカウント" : current() ? "接続済みのアカウント" : "AI アカウントを追加")}</h2>
        <Show when={!loading() && current()}><button type="button" class="primary" aria-haspopup="dialog"
          onClick={()=>show()}><Plus aria-hidden="true"/>{t("アカウントを追加")}</button></Show>
      </div>
      <Show when={!loading()} fallback={<small>{t("読み込み中…")}</small>}>
        <Show when={current()} fallback={<Choices/>}>
          <div class="ai-split">
            <div class="ai-picker" role="group" aria-label={t("AI アカウント")}>
              <For each={[...accounts().keys()]}>{id=>{
                const item=()=>accounts().get(id)!;
                return <button type="button" class="quiet" aria-pressed={id===current() ? "true" : "false"} onClick={()=>select(id)}>
                  {item().account ? <i class="ai-logo" data-provider={item().account} aria-hidden="true"/> : item().keyProvider ? <KeyRound/> : <Boxes/>}
                  <span><strong>{item().label}</strong><small>{item().host && duplicates().has(id) ? item().host : t(item().keyProvider ? "API キー" : "接続済み")}</small></span>
                </button>;
              }}</For>
            </div>
            <Show when={current()} keyed>{id=>{
              const item=()=>accounts().get(id)!;
              return <div class="ai-panel details">
                <Show when={item().account} fallback={<strong>{item().label}</strong>}>{account=>
                  <AccountDetails account={account()} host={item().host} name={item().label} run={run} rename={()=>show(item().host)}/>}
                </Show>
                <Show when={item().keyProvider}>{provider=><ModelKeys providers={props.keys} provider={provider()}
                  disabled={props.disabled || props.keysDisabled} save={saveKey}/>}</Show>
                <ModelVisibilitySettings catalog={props.catalog.filter(item=>accountID(item)===id)} loading={props.loading}
                  visibility={props.visibility} update={props.update} refresh={props.refresh}/>
              </div>;
            }}</Show>
          </div>
        </Show>
      </Show>
      <dialog ref={dialog} class="settings ai-add" aria-label={title()} onClose={()=>{if (!dialog.open) {edit("");pick(false);}}}
        onCancel={event=>{if (props.disabled) event.preventDefault();}}
        onClick={event=>{if (!props.disabled && clickedBackdrop(event)) dialog.close();}}>
        <div class="ai-heading"><h2>{title()}</h2>
          <button type="button" class="quiet ai-more" aria-label={t("閉じる")} onClick={()=>dialog.close()}><X aria-hidden="true"/></button>
        </div>
        <Show when={picking()}>{editing() ? <Address/> : <Choices/>}</Show>
      </dialog>
    </fieldset>
    <Show when={phase()}><div role="status">{phase()}
      <Show when={pending()}>{controller=><button type="button" onClick={()=>controller().abort()}>{t("キャンセル")}</button>}</Show>
    </div></Show>
    <Show when={readError()}><div role="alert">{readError()}
      <button type="button" disabled={props.disabled || loading()} onClick={reload}>{t("再試行")}</button>
    </div></Show>
    <Show when={failure()}>{problem=><div role="alert">{problem().message}
      <button type="button" disabled={props.disabled || loading()} onClick={()=>run(problem().retry)}>{t("再試行")}</button></div>}</Show>
  </div>;
}
