import { requestError, translate } from "../language";
import { latestRequest } from "../workspace-changes";
import { useEffect, useRef, useState } from "react";
import { Plus, Layers3 } from "lucide-react";
import "./gateway.css";
import type { RequestClient } from "../../contract/request";
import type { SubscriptionRequests } from "../../contract/assistant";
import { workspaceAddressHost, serviceName, type Gateway, type GatewayService, type GatewayRequests } from "../../contract/gateway";

type Props = {
  api: RequestClient<GatewayRequests & Pick<SubscriptionRequests, "cancelSignIn">>;
  disabled:boolean; lock:(locked:boolean)=>void;
  dreamHost?:string;
  accounts:Gateway[]; setAccounts:(accounts:Gateway[])=>void;
  reload:()=>Promise<void>; disconnected:(host:string)=>void;
};

export function useGatewaySettings({api,disabled,lock,reload,disconnected,dreamHost,accounts,setAccounts,installed}:Props & {installed:boolean}) {
  const [listed,setListed]=useState<Record<string,GatewayService[]>>({});
  const [address,setAddress]=useState("");
  const [loaded,setLoaded]=useState(false);
  const [names,setNames]=useState<Record<string,string>>({});
  const [pending,setPending]=useState("");
  const [error,setError]=useState("");
  const [accountList]=useState(latestRequest);
  const active=useRef(false);
  function loadAccounts() {
    setError("");
    void accountList.run(()=>api.gateways({}),items=>{setAccounts(items);setLoaded(true);},reason=>setError(requestError(reason)));
  }
  useEffect(()=>{
    if (!installed) return;
    loadAccounts();
    return ()=>{ accountList.cancel(); if (active.current) void api.cancelSignIn({}).catch(()=>{}); };
  },[api,setAccounts,accountList,installed]);

  async function run(message:string,task:()=>Promise<void>) {
    if (active.current) return;
    accountList.cancel();
    active.current=true; lock(true); setPending(message); setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally {
      setPending("");
      await accountList.run(()=>api.gateways({}),setAccounts,reason=>setError(requestError(reason)));
      try { await reload(); }
      catch (reason) { setError(requestError(reason)); }
      active.current=false; lock(false);
    }
  }

  function refresh(host:string) {
    return api.gatewayRefresh({host}).then(services=>setListed(current=>({...current,[host]:services})));
  }

  function connect(host:string,service?:string,adding=false) {
    void run(translate("ブラウザでログインしてください。"),async()=>{
      await api.gatewayLogin({host,service,adding});
      if (adding) setAddress("");
      setPending(translate("サービスを確認中…"));
      await refresh(host);
    });
  }

  function addAccount() {
    if (!loaded || disabled || !address.trim()) return;
    try {
      const host=workspaceAddressHost(address);
      setAddress(`https://${host}`);
      if (accounts.some(item=>item.host===host)) return setError(translate("登録済みです。接続を更新するには再ログインしてください。"));
      connect(host,undefined,true);
    } catch (reason) { setError(requestError(reason)); }
  }

  const status = <>
    {pending && <div role="status">{pending}<button type="button" onClick={()=>void api.cancelSignIn({}).catch(reason=>setError(requestError(reason)))}>{translate("中止")}</button></div>}
    {error && <p role="alert">{error} {!loaded && <button type="button" disabled={disabled} onClick={loadAccounts}>{translate("再試行")}</button>}</p>}
  </>;
  const providers = <fieldset className="details gateway-accounts" data-setting="providers.gateway"><legend>{translate("プロバイダーアカウント")}</legend>
    <div className="gateway-brand"><Layers3 aria-hidden/>Databricks · Unity AI Gateway</div>
    <small>{translate("ワークスペースごとにアカウントを追加できます。モデルと MCP サービスは接続先ごとに管理されます。変更はすぐに反映されます。")}</small>
    <div className="gateway-add">
      <label>{translate("ワークスペース URL")}<input disabled={disabled} autoCapitalize="none" spellCheck={false} placeholder="https://…cloud.databricks.com" value={address}
        onChange={event=>{setAddress(event.target.value);setError("");}}
        onKeyDown={event=>{if (event.key==="Enter" && !event.nativeEvent.isComposing) {event.preventDefault();addAccount();}}}/></label>
      <button type="button" disabled={disabled || !loaded || !address.trim()} onClick={addAccount}><Plus aria-hidden/>{translate("アカウントを追加")}</button>
    </div>
    {status}
    {accounts.map(({host,services})=><div className="gateway-account" key={host} data-host={host} role="group" aria-label={host}>
        <div><bdi>{host}</bdi><small>MCP · {services.length} {translate("件有効")}</small>
          {dreamHost===host && <small id="dream-disconnect">{translate("接続を解除すると Dreaming が停止し、整理待ちの対話は再開後も自動整理されません。会話履歴は残ります。")}</small>}
        </div>
        <div className="actions">
          <button type="button" disabled={disabled} onClick={()=>connect(host)}>{translate("再ログイン")}</button>
          <button type="button" disabled={disabled} aria-describedby={dreamHost===host ? "dream-disconnect" : undefined} onClick={()=>run(translate("接続を解除中…"),async()=>{
            await api.gatewayLogout({host}); disconnected(host); setListed(current=>({...current,[host]:[]}));
          })}>{translate("接続を解除")}</button></div>
      </div>)}
  </fieldset>;

  const connectors = <fieldset className="details gateway-accounts" data-setting="connectors.services" tabIndex={-1}>
    <legend>{translate("コネクタ")}</legend>
    <small>{translate("接続したアカウントの MCP サービスを管理します。")}</small>
    {status}
    {accounts.map(({host,services})=>{
      const choices=listed[host] ?? [];
      const change=(name:string,enabled:boolean)=>run(translate("サービスを保存中…"),async()=>{
        await api.gatewayServices({host,services:enabled ? [...services,serviceName(name.trim())] : services.filter(item=>item!==name)});
        if (enabled) setNames(current=>({...current,[host]:""}));
        await refresh(host);
      });
      return <details key={host} data-host={host}><summary><bdi>{host}</bdi><small>MCP · {services.length} {translate("件有効")}</small></summary>
        <div className="actions"><button type="button" disabled={disabled} onClick={()=>run(translate("サービスを確認中…"),()=>refresh(host))}>{translate("一覧を更新")}</button></div>
        {Array.from(new Set([...services,...choices.map(item=>item.name)])).map(name=>{
          const item=choices.find(service=>service.name===name);
          const enabled=services.includes(name);
          return <div className="actions" key={name}>
            <label aria-description={item?.comment}><input type="checkbox" disabled={disabled} checked={enabled} onChange={event=>change(name,event.target.checked)}/>{name}</label>
            {enabled && (item?.signInState==="signedIn" ? translate("接続済み") : <button type="button" disabled={disabled} onClick={()=>connect(host,name)}>{item?.signInState==="signInRequired" ? translate("要ログイン") : translate("状態不明 · ログイン")}</button>)}
          </div>;
        })}
        <label>{translate("サービスを直接追加")}<input disabled={disabled} placeholder="catalog.schema.service" value={names[host] ?? ""} onChange={event=>setNames({...names,[host]:event.target.value})}/></label>
        <button type="button" disabled={disabled || !names[host]?.trim()} onClick={()=>change(names[host]!,true)}>{translate("追加")}</button>
      </details>;
    })}
  </fieldset>;
  return {providers,connectors};
}
