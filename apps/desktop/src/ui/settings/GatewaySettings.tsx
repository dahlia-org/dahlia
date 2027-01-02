import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { latestRequest } from "../workspace-changes";
import { createSignal, createEffect, For, untrack } from "solid-js";
import "./gateway.css";
import type { RequestClient } from "../../contract/request";
import type { SubscriptionRequests } from "../../contract/assistant";
import { serviceName, type Gateway, type GatewayService, type GatewayRequests } from "../../contract/gateway";

type Props = {
  api: RequestClient<Pick<GatewayRequests,"gateways"|"gatewayRefresh"|"gatewayLogin"|"gatewayLogout"|"gatewayServices"> & Pick<SubscriptionRequests, "cancelSignIn">>;
  disabled:boolean; lock:(locked:boolean)=>void;
  reload:()=>Promise<void>; disconnected:(host:string)=>void;
};

export function GatewaySettings(props:Props) {
  const {api,lock,reload,disconnected}=untrack(()=>props);
  const translate=createTranslator();
  const [accounts,setAccounts]=createSignal<Gateway[]>([]);
  const [listed,setListed]=createSignal<Record<string,GatewayService[]>>({});
  const [loaded,setLoaded]=createSignal(false);
  const [names,setNames]=createSignal<Record<string,string>>({});
  const [pending,setPending]=createSignal("");
  const [error,setError]=createSignal("");
  const accountList=latestRequest();
  const [signingIn,login]=createSignal(false);
  let active=false;
  function readAccounts() {
    setLoaded(false);
    return accountList.run(()=>api.gateways({}),items=>{setAccounts(items);setLoaded(true);},reason=>{
      setAccounts([]);
      setError(requestError(reason));
    });
  }
  function loadAccounts() {
    setAccounts([]);
    setError("");
    setListed({});
    setNames({});
    void readAccounts();
  }
  createEffect(()=>true,()=>{
    loadAccounts();
    return ()=>{ accountList.cancel(); if (untrack(signingIn)) void api.cancelSignIn({}).catch(()=>{}); };
  });

  async function run(message:string,task:()=>Promise<void>) {
    if (active) return;
    accountList.cancel();
    active=true; lock(true); setPending(message); setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally {
      setPending("");
      await readAccounts();
      try { await reload(); }
      catch (reason) { setError(requestError(reason)); }
      active=false; lock(false);
    }
  }

  function refresh(host:string) {
    return api.gatewayRefresh({host}).then(services=>{setListed(current=>({...current,[host]:services}));});
  }

  function connect(host:string,service?:string) {
    void run(translate("ブラウザでログインしてください。"),async()=>{
      login(true);
      try { await api.gatewayLogin({host,service}); } finally { login(false); }
      setPending(translate("サービスを確認中…"));
      await refresh(host);
    });
  }

  const status = <>
    {pending() && <div role="status">{pending()}{signingIn() && <button type="button"
      onClick={()=>void api.cancelSignIn({}).catch(reason=>setError(requestError(reason)))}>{translate("中止")}</button>}</div>}
    {error() && <p role="alert">{error()} {!loaded() && <button type="button" disabled={props.disabled} onClick={loadAccounts}>{translate("再試行")}</button>}</p>}
  </>;
  return <fieldset class="details gateway-accounts" data-setting="connectors.services" tabindex={-1}>
    <legend>{translate("コネクタ")}</legend>
    <small>{translate("ワークスペースごとに、使用する MCP サービスを選択します。")}</small>
    {status}
    <For each={accounts()} keyed={account=>account.host}>{account=>{
      const host=untrack(account).host;
      const choices=()=>listed()[host] ?? [];
      const change=(name:string,enabled:boolean)=>run(translate("サービスを保存中…"),async()=>{
        await api.gatewayServices({host,services:enabled ? [...account().services,serviceName(name.trim())] : account().services.filter(item=>item!==name)});
        if (enabled) setNames(current=>({...current,[host]:""}));
        await refresh(host);
      });
      return <details data-host={host}><summary><bdi>{host}</bdi><small>MCP · {account().services.length} {translate("件有効")}</small></summary>
        <div class="actions"><button type="button" disabled={props.disabled} onClick={()=>run(translate("サービスを確認中…"),()=>refresh(host))}>{translate("一覧を更新")}</button>
          {!account().managed && <>
            <button type="button" disabled={props.disabled} onClick={()=>connect(host)}>{translate("再ログイン")}</button>
            <button type="button" disabled={props.disabled} onClick={()=>run(translate("接続を解除中…"),async()=>{
              await api.gatewayLogout({host}); disconnected(host); setListed(current=>({...current,[host]:[]}));
            })}>{translate("接続を解除")}</button>
          </>}</div>
        {Array.from(new Set([...account().services,...choices().map(item=>item.name)])).map(name=>{
          const item=choices().find(service=>service.name===name);
          const enabled=account().services.includes(name);
          return <div class="actions">
            <label aria-description={item?.comment}><input type="checkbox" disabled={props.disabled} checked={enabled} onChange={event=>{event.currentTarget.checked=enabled;void change(name,!enabled);}}/>{name}</label>
            {enabled && (item?.signInState==="signedIn" ? translate("接続済み") : <button type="button" disabled={props.disabled} onClick={()=>connect(host,name)}>{item?.signInState==="signInRequired" ? translate("要ログイン") : translate("状態不明 · ログイン")}</button>)}
          </div>;
        })}
        <label>{translate("サービスを直接追加")}<input disabled={props.disabled} placeholder="catalog.schema.service" value={names()[host] ?? ""} onInput={event=>setNames({...names(),[host]:event.currentTarget.value})}/></label>
        <button type="button" disabled={props.disabled || !names()[host]?.trim()} onClick={()=>change(names()[host]!,true)}>{translate("追加")}</button>
      </details>;
    }}</For>
  </fieldset>;
}
