import { createSignal, createEffect, Show, untrack } from "solid-js";
import { Eye, EyeOff, Plus, X } from "@lucide/solid";
import type { ConnectionRequests, McpDraft } from "../../contract/connections";
import type { RequestClient } from "../../contract/request";
import { clickedBackdrop } from "../dialog-backdrop";
import { createTranslator } from "../language";
import { requestError } from "../language-core";

import type { McpChoice, SavedMcp } from "./mcp-choices";
type Props={
  api:RequestClient<ConnectionRequests>;choice?:McpChoice|SavedMcp;close:()=>void;
  saved:(result:ConnectionRequests["connections"]["response"])=>void;
};

function Field(props:{
  label:string;value:string;update:(value:string)=>void;secret?:boolean;multiline?:boolean;placeholder?:string;
}) {
  const t=createTranslator();
  const [visible,setVisible]=createSignal(false);
  const masked=()=>props.secret && !visible();
  const multiline=()=>/[\r\n]/.test(props.value);
  return <div class="mcp-field">
    {props.multiline || multiline() && !masked()
      ? <textarea aria-label={props.label} placeholder={props.placeholder} value={props.value} spellcheck={false} autocomplete="off" dir="ltr"
          rows={multiline() ? 3 : 1} class={masked() ? "masked" : undefined} onInput={e=>props.update(e.currentTarget.value)}/>
      : <input aria-label={props.label} placeholder={props.placeholder} value={props.value} spellcheck={false} autocomplete="off" dir="ltr"
          type={masked() ? "password" : "text"} onInput={e=>props.update(e.currentTarget.value)}/>}
    {props.secret && <button type="button" aria-label={t(visible() ? "{0} を隠す" : "{0} を表示",props.label)}
      onClick={()=>setVisible(!visible())}>{visible() ? <EyeOff/> : <Eye/>}</button>}
  </div>;
}

function Rows(props:{
  title:string;add:string;rows:[string,string][];setRows:(value:[string,string][])=>void;
  keys?:string;secret?:boolean;multiline?:boolean;hint?:string;
}) {
  const t=createTranslator();
  return <div class="mcp-rows">
    <div><strong>{props.title}</strong><button type="button" onClick={()=>props.setRows([...props.rows,["",""]])}><Plus/>{props.add}</button></div>
    <Show when={props.rows.length} keyed>{count=>Array.from({length:count},(_,i)=>{
      const label=()=>props.title+" "+(i+1);
      const update=(pair:[string,string])=>props.setRows(props.rows.with(i,pair));
      return <div>
        {props.keys && <Field label={props.keys+" "+(i+1)} value={props.rows[i][0]} placeholder={props.keys} update={name=>update([name,props.rows[i][1]])}/>}
        <Field label={label()} value={props.rows[i][1]} secret={props.secret} multiline={props.multiline} update={text=>update([props.rows[i][0],text])}/>
        <button type="button" aria-label={t("{0} を削除",label())} onClick={()=>props.setRows(props.rows.filter((_,index)=>index!==i))}><X/></button>
      </div>;
    })}</Show>
    {props.hint && <small>{props.hint}</small>}
  </div>;
}

function DraftFields(props:{draft:McpDraft;set:(value:McpDraft)=>void}) {
  const t=createTranslator();
  const stdio=()=>props.draft.type==="stdio" && props.draft;
  const http=()=>props.draft.type==="http" && props.draft;
  return <>
    <label>{t("名前")}<input dir="ltr" autocomplete="off" spellcheck={false} value={props.draft.name} onInput={e=>props.set({...props.draft,name:e.target.value})}/></label>
    <Show when={stdio()}>{draft=><>
      <label>{t("起動コマンド")}<input dir="ltr" autocomplete="off" spellcheck={false} value={draft().command} onInput={e=>props.set({...draft(),command:e.target.value})}/></label>
      <Rows title={t("コマンド引数")} add={t("引数を追加")} rows={draft().args.map(value=>["",value])}
        hint={t("引数は 1 行に 1 つずつ入力してください。空白を含む引数も引用符は不要です。")}
        setRows={rows=>props.set({...draft(),args:rows.map(([,value])=>value)})}/>
      <Rows title={t("環境変数")} add={t("変数を追加")} rows={draft().env} keys={t("変数名")} secret multiline
        setRows={env=>props.set({...draft(),env})}/>
      <Rows title={t("引き継ぐ環境変数")} add={t("変数を追加")} rows={draft().inherit.map(value=>["",value])}
        setRows={rows=>props.set({...draft(),inherit:rows.map(([,value])=>value)})}/>
    </>}</Show>
    <Show when={http()}>{draft=><>
      <div>URL<Field label="URL" value={draft().url} secret={/[?#]/.test(draft().url)} update={url=>props.set({...draft(),url})}/></div>
      <Rows title={t("HTTP ヘッダー")} add={t("ヘッダーを追加")} rows={draft().headers} keys={t("ヘッダー名")} secret
        setRows={headers=>props.set({...draft(),headers})}/>
      <Rows title={t("環境変数から読み込むヘッダー")} add={t("ヘッダーを追加")} rows={draft().envHeaders} keys={t("ヘッダー名")}
        setRows={envHeaders=>props.set({...draft(),envHeaders})}/>
      <label>{t("Bearer トークンの環境変数名")}<input dir="ltr" spellcheck={false} autocomplete="off" value={draft().bearer}
        onInput={e=>props.set({...draft(),bearer:e.target.value})}/></label>
    </>}</Show>
  </>;
}

export function McpImportDialog(props:Props) {
  const {api,choice,close,saved}=untrack(()=>({...props}));
  const t=createTranslator();
  const id=choice && "id" in choice ? choice.id : undefined;
  const item=choice && "item" in choice ? choice.item : undefined;
  const gateway=choice && !item && !id ? choice : undefined;
  let dialog!:HTMLDialogElement;
  const [draft,setDraft]=createSignal<McpDraft|undefined>(choice ? undefined :
    {type:"stdio",name:"",command:"",args:[],env:[],inherit:[]});
  let alternate:McpDraft={type:"http",name:"",url:"",headers:[],envHeaders:[],bearer:""};
  function switchType(type:McpDraft["type"]) {
    const value=draft();
    if (!value || value.type===type) return;
    setDraft({...alternate,name:value.name});
    alternate=value;
  }
  const [original,setOriginal]=createSignal<McpDraft>();
  const [service,setService]=createSignal(choice?.name ?? "");
  const [busy,setBusy]=createSignal(false);
  const [error,setError]=createSignal("");
  createEffect(()=>true,()=>{
    const node=dialog!;
    node.showModal();
    return ()=>node.close();
  });
  createEffect(()=>true,()=>{
    const request=item ? {source:item.source,digest:item.digest} : id ? {id} : undefined;
    if (!request) return;
    let active=true;
    void api.importDraft(request).then(result=>{
      if (active) { setOriginal(result);setDraft(result); }
    }).catch(reason=>{if (active) setError(requestError(reason));});
    return ()=>{active=false;};
  });
  createEffect(original,value=>{if (value || !choice) dialog.querySelector("input")?.focus();});
  function changedTarget() {
    const value=draft(),before=original();
    return value?.type==="http" && before?.type==="http" && value.url!==before.url &&
      !!(value.headers.length || value.envHeaders.length || value.bearer);
  }
  function incomplete() {
    const value=draft();
    return gateway ? !service().trim() : !value?.name.trim() || !(value.type==="stdio" ? value.command : value.url).trim();
  }

  async function submit() {
    if (busy() || incomplete()) return;
    const value=draft();
    setBusy(true);
    setError("");
    try {
      if (gateway) saved(await api.connections({action:"add",host:gateway.endpoint,service:service().trim()}));
      else if (value) {
        if (id) saved(await api.connections({action:"edit",id,draft:value}));
        else if (item) saved(await api.connections({action:"import",source:item.source,digest:item.digest,draft:value}));
        else saved(await api.connections({action:"create",draft:value}));
      } else return;
      close();
    } catch (reason) { setError(requestError(reason));setBusy(false); }
  }
  return <dialog ref={dialog} class="settings mcp-confirm" aria-labelledby="mcp-confirm-title"
    onCancel={event=>{event.preventDefault();if (!busy()) close();}}
    onClick={event=>{if (!busy() && clickedBackdrop(event)) close();}}
    onKeyDown={event=>{if (event.key==="Enter" && event.target instanceof HTMLInputElement) event.preventDefault();}}>
    <div class="actions"><h2 id="mcp-confirm-title">{choice ? t(id ? "{0} を編集" : "{0} を Dahlia に追加",choice.name) : t("MCP サーバーを追加")}</h2>
      <button type="button" disabled={busy()} aria-label={t("閉じる")} onClick={close}><X/></button></div>
    {gateway && <p>Unity Gateway · {gateway.endpoint}</p>}
    <fieldset disabled={busy()}>
      {!choice && <div class="mcp-type" role="group" aria-label={t("接続方式")}>
        <button type="button" aria-pressed={draft()?.type==="stdio" ? "true" : "false"} onClick={()=>switchType("stdio")}>{t("起動コマンド")}</button>
        <button type="button" aria-pressed={draft()?.type==="http" ? "true" : "false"} onClick={()=>switchType("http")}>URL</button>
      </div>}
      {gateway && <label>{t("MCP サービス名")}<input value={service()} onInput={e=>setService(e.target.value)}/></label>}
      <Show when={draft()}>{value=><DraftFields draft={value()} set={setDraft}/>}</Show>
      {!gateway && !draft() && !error() && <small>{t("読み込み中…")}</small>}
      {changedTarget() &&
        <small class="mcp-warning">{t("変更後の URL にもヘッダーと認証情報が送信されます。送信先を確認してください。")}</small>}
      {item?.disabled && <small>{t("元の設定でオフ")}</small>}
      {!!item?.ignored.length && <small>{t("コピーしない設定：{0}",item.ignored.join(", "))}</small>}
      {!gateway && <small>{t("接続設定はこの Mac のキーチェーンに保存します。")}</small>}
      {id ? <small>{t("オン・オフの状態は維持されます。Bot の取り込み元として使用中の場合は再設定が必要です。")}</small> :
        <small>{t("追加時はオフです。信頼できるサーバーだけをオンにしてください。")}</small>}
    </fieldset>
    {error() && <p role="alert">{error()}</p>}
    <div class="actions">
      <button type="button" disabled={busy()} onClick={close}>{t("キャンセル")}</button>
      <button type="button" class="primary" disabled={busy() || incomplete()}
        onClick={()=>void submit()}>{id ? t("保存") : item ? t("Dahlia にコピー") : t("追加")}</button>
    </div>
  </dialog>;
}
