import { createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { Cable, RefreshCw, Settings2 } from "@lucide/solid";
import type { ChatClient } from "../../contract/chat-window";
import type { ServiceSelection } from "../../contract/gateway";
import { serviceCatalog, serviceSelection, type Catalog } from "../service-catalog";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import "../external-tools.css";

export function createServiceAccess(api:Pick<ChatClient,"gateways">,changes:EventTarget,services:()=>boolean,required?:string) {
  const [catalog,display]=createSignal<Catalog>();
  const request=latestRequest();
  const selection=createMemo(()=>serviceSelection(services() ? catalog() : undefined));
  function refresh() {
    if (!services()) return;
    display(current=>({options:current?.options ?? [],choice:current?.choice,loading:true}));
    void request.run(()=>api.gateways({}),
      accounts=>display(current=>serviceCatalog(accounts,current?.choice,required)),
      reason=>display(current=>({choice:current?.choice,options:[],loading:false,error:requestError(reason)})));
  }
  function choose(choice?:ServiceSelection) {display(current=>current && {...current,choice});}
  function reset() {
    request.cancel();
    display(undefined);
  }
  onCleanup(request.cancel);
  onCleanup(observeWorkspace(changes,event=>{
    if (event.kind==="preferences" && event.providerAccounts && catalog()) refresh();
  }));
  return {catalog,selection,refresh,choose,reset,required};
}

const key=(item:ServiceSelection)=>item.host+"/"+item.service;

export function ServicePicker(props:{access:ReturnType<typeof createServiceAccess>;disabled:boolean;manage?:()=>Promise<boolean>;subscriptions?:boolean}) {
  const t=createTranslator();
  const {catalog,refresh,choose,selection,required}=props.access;
  const [error,fail]=createSignal("");
  async function configure() {
    fail("");
    try {
      if (!await props.manage?.()) fail(t("ダイアログを閉じてから再度お試しください。"));
    } catch (reason) {fail(requestError(reason));}
  }
  const label=()=>t("今回だけ使う外部 MCP");
  return <Show when={catalog()} fallback={<button class="service-start" type="button" disabled={props.disabled} onClick={refresh}>
    <Cable/>{t("外部 MCP を選択…")}</button>}>{data=>{
    const selected=()=>{
      const item=data().choice;
      return item==="removed" ? item : item ? key(item) : "-1";
    };
    return <div class="service-picker" aria-busy={data().loading ? "true" : "false"}>
      <div class="service-heading">
        <span>{label()}</span>
        <Show when={props.manage}><button type="button" class="quiet service-manage" disabled={props.disabled} onClick={configure}><Settings2/>{t("接続を管理")}</button></Show>
        <button class="quiet" type="button" disabled={props.disabled || data().loading} onClick={refresh} aria-label={t("一覧を更新")}><RefreshCw/></button>
      </div>
      <Show when={data().options.length}><select aria-label={label()} disabled={props.disabled || data().loading}
        onChange={event=>choose(data().options.find(item=>key(item)===event.currentTarget.value))}>
        <Show when={selected()==="removed"}><option value="removed" selected disabled>{t("選択してください")}</option></Show>
        <option value="-1" selected={selected()==="-1"}>{t("使わない")}</option>
        <For each={data().options}>{item=><option value={key(item)} selected={selected()===key(item)}>{item.service} · {item.host}</option>}</For>
      </select></Show>
      <Show when={data().loading}><small role="status">{t("接続を確認中…")}</small></Show>
      <Show when={data().error}><div class="service-problem" role="alert"><span>{data().error}</span>
        <button type="button" disabled={props.disabled} onClick={refresh}>{t("再試行")}</button></div></Show>
      <Show when={!data().loading && !data().error && !data().options.length}><small>{t("設定で Databricks に接続し、{0} を有効にしてください。",required ?? t("MCP サービス"))}</small></Show>
      <Show when={selected()==="removed"}><small role="alert">{t("選択した接続が無効になりました。別の接続を選ぶか、選択を解除してください。")}</small></Show>
      <Show when={props.subscriptions && selection().value}><small role="status">
        {t("対応するサービスでは資料の参照や更新の購読もできます。回答が終わると購読は停止します。")}
      </small></Show>
      <Show when={selection().blocked && !data().loading}><button type="button" disabled={props.disabled} onClick={()=>choose()}>{t("選択を解除")}</button></Show>
      <Show when={error()}><small role="alert">{error()}</small></Show>
    </div>;
  }}</Show>;
}
