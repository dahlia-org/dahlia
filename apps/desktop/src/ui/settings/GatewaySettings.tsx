import { requestError, translate } from "../language";
import { latestRequest } from "../workspace-changes";
import { useEffect, useRef, useState } from "react";
import "./gateway.css";
import type { RequestClient } from "../../contract/request";
import type { SubscriptionRequests } from "../../contract/assistant";
import { serviceName, type Gateway, type GatewayService, type GatewayRequests } from "../../contract/gateway";

type Props = {
  api: RequestClient<GatewayRequests & Pick<SubscriptionRequests, "cancelSignIn">>;
  disabled:boolean; lock:(locked:boolean)=>void;
  reload:()=>Promise<void>; disconnected:(host:string)=>void;
};

export function useGatewaySettings({api,disabled,lock,reload,disconnected}:Props) {
  const [accounts,setAccounts]=useState<Gateway[]>([]);
  const [listed,setListed]=useState<Record<string,GatewayService[]>>({});
  const [loaded,setLoaded]=useState(false);
  const [names,setNames]=useState<Record<string,string>>({});
  const [pending,setPending]=useState("");
  const [error,setError]=useState("");
  const [accountList]=useState(latestRequest);
  const active=useRef(false);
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
  useEffect(()=>{
    loadAccounts();
    return ()=>{ accountList.cancel(); if (active.current) void api.cancelSignIn({}).catch(()=>{}); };
  },[api,accountList]);

  async function run(message:string,task:()=>Promise<void>) {
    if (active.current) return;
    accountList.cancel();
    active.current=true; lock(true); setPending(message); setError("");
    try { await task(); }
    catch (reason) { setError(requestError(reason)); }
    finally {
      setPending("");
      await readAccounts();
      try { await reload(); }
      catch (reason) { setError(requestError(reason)); }
      active.current=false; lock(false);
    }
  }

  function refresh(host:string) {
    return api.gatewayRefresh({host}).then(services=>setListed(current=>({...current,[host]:services})));
  }

  function connect(host:string,service?:string) {
    void run(translate("ブラウザでログインしてください。"),async()=>{
      await api.gatewayLogin({host,service});
      setPending(translate("サービスを確認中…"));
      await refresh(host);
    });
  }

  const status = <>
    {pending && <div role="status">{pending}<button type="button" onClick={()=>void api.cancelSignIn({}).catch(reason=>{
      setAccounts([]);
      setError(requestError(reason));
    })}>{translate("中止")}</button></div>}
    {error && <p role="alert">{error} {!loaded && <button type="button" disabled={disabled} onClick={loadAccounts}>{translate("再試行")}</button>}</p>}
  </>;
  const connectors = <fieldset className="details gateway-accounts" data-setting="connectors.services" tabIndex={-1}>
    <legend>{translate("コネクタ")}</legend>
    <small>{translate("ワークスペースごとに、使用する MCP サービスを選択します。")}</small>
    {status}
    {accounts.map(({host,services,managed})=>{
      const choices=listed[host] ?? [];
      const change=(name:string,enabled:boolean)=>run(translate("サービスを保存中…"),async()=>{
        await api.gatewayServices({host,services:enabled ? [...services,serviceName(name.trim())] : services.filter(item=>item!==name)});
        if (enabled) setNames(current=>({...current,[host]:""}));
        await refresh(host);
      });
      return <details key={host} data-host={host}><summary><bdi>{host}</bdi><small>MCP · {services.length} {translate("件有効")}</small></summary>
        <div className="actions"><button type="button" disabled={disabled} onClick={()=>run(translate("サービスを確認中…"),()=>refresh(host))}>{translate("一覧を更新")}</button>
          {!managed && <>
            <button type="button" disabled={disabled} onClick={()=>connect(host)}>{translate("再ログイン")}</button>
            <button type="button" disabled={disabled} onClick={()=>run(translate("接続を解除中…"),async()=>{
              await api.gatewayLogout({host}); disconnected(host); setListed(current=>({...current,[host]:[]}));
            })}>{translate("接続を解除")}</button>
          </>}</div>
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
  return {accounts,loading:!loaded && !error,accountError:loaded ? "" : error,connectors,reload:loadAccounts};
}
