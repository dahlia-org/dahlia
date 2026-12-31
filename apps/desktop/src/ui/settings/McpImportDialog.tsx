import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { Eye, EyeOff, Plus, X } from "lucide-react";
import type { Candidate, Connection, ConnectionRequests, McpDraft } from "../../contract/connections";
import type { RequestClient } from "../../contract/request";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError, translate as t } from "../language";

export type McpChoice={name:string;endpoint:string;sources:(Candidate["source"]|"Unity")[];item?:Candidate};
export type SavedMcp=Exclude<Connection,{source:"Unity"}>;
type Props={
  api:RequestClient<ConnectionRequests>;choice?:McpChoice|SavedMcp;close:()=>void;
  saved:(result:ConnectionRequests["connections"]["response"])=>void;
};

function Field({label,value,update,secret=false,multiline=false,placeholder}:{
  label:string;value:string;update:(value:string)=>void;secret?:boolean;multiline?:boolean;placeholder?:string;
}) {
  const [visible,setVisible]=useState(false);
  const props={"aria-label":label,value,placeholder,spellCheck:false,autoComplete:"off",dir:"ltr"};
  return <div className="mcp-field">
    {multiline || /[\r\n]/.test(value) && (!secret || visible)
      ? <textarea {...props} rows={/[\r\n]/.test(value) ? 3 : 1} className={secret && !visible ? "masked" : undefined} onChange={e=>update(e.target.value)}/>
      : <input {...props} type={secret && !visible ? "password" : "text"} onChange={e=>update(e.target.value)}/>}
    {secret && <button type="button" aria-label={t(visible ? "{0} を隠す" : "{0} を表示",label)}
      onClick={()=>setVisible(!visible)}>{visible ? <EyeOff/> : <Eye/>}</button>}
  </div>;
}

function Rows({title,add,rows,setRows,keys,secret,multiline,hint}:{
  title:string;add:string;rows:[string,string][];setRows:(value:[string,string][])=>void;
  keys?:string;secret?:boolean;multiline?:boolean;hint?:string;
}) {
  return <div className="mcp-rows">
    <div><strong>{title}</strong><button type="button" onClick={()=>setRows([...rows,["",""]])}><Plus/>{add}</button></div>
    {rows.map(([key,value],i)=>{
      const label=`${title} ${i+1}`;
      const update=(pair:[string,string])=>setRows(rows.with(i,pair));
      return <div key={`${rows.length}-${i}`}>
        {keys && <Field label={`${keys} ${i+1}`} value={key} placeholder={keys} update={name=>update([name,value])}/>}
        <Field label={label} value={value} secret={secret} multiline={multiline} update={text=>update([key,text])}/>
        <button type="button" aria-label={t("{0} を削除",label)} onClick={()=>setRows(rows.filter((_,index)=>index!==i))}><X/></button>
      </div>;
    })}
    {hint && <small>{hint}</small>}
  </div>;
}

function DraftFields({draft,set}:{draft:McpDraft;set:(value:McpDraft)=>void}) {
  return <>
    <label>{t("名前")}<input dir="ltr" autoComplete="off" spellCheck={false} value={draft.name} onChange={e=>set({...draft,name:e.target.value})}/></label>
    {draft.type==="stdio" ? <>
      <label>{t("起動コマンド")}<input dir="ltr" autoComplete="off" spellCheck={false} value={draft.command} onChange={e=>set({...draft,command:e.target.value})}/></label>
      <Rows title={t("コマンド引数")} add={t("引数を追加")} rows={draft.args.map(value=>["",value])}
        hint={t("引数は 1 行に 1 つずつ入力してください。空白を含む引数も引用符は不要です。")}
        setRows={rows=>set({...draft,args:rows.map(([,value])=>value)})}/>
      <Rows title={t("環境変数")} add={t("変数を追加")} rows={draft.env} keys={t("変数名")} secret multiline
        setRows={env=>set({...draft,env})}/>
      <Rows title={t("引き継ぐ環境変数")} add={t("変数を追加")} rows={draft.inherit.map(value=>["",value])}
        setRows={rows=>set({...draft,inherit:rows.map(([,value])=>value)})}/>
    </> : <>
      <div>URL<Field label="URL" value={draft.url} secret={/[?#]/.test(draft.url)} update={url=>set({...draft,url})}/></div>
      <Rows title={t("HTTP ヘッダー")} add={t("ヘッダーを追加")} rows={draft.headers} keys={t("ヘッダー名")} secret
        setRows={headers=>set({...draft,headers})}/>
      <Rows title={t("環境変数から読み込むヘッダー")} add={t("ヘッダーを追加")} rows={draft.envHeaders} keys={t("ヘッダー名")}
        setRows={envHeaders=>set({...draft,envHeaders})}/>
      <label>{t("Bearer トークンの環境変数名")}<input dir="ltr" spellCheck={false} autoComplete="off" value={draft.bearer}
        onChange={e=>set({...draft,bearer:e.target.value})}/></label>
    </>}
  </>;
}

export function McpImportDialog({api,choice,close,saved}:Props) {
  const id=choice && "id" in choice ? choice.id : undefined;
  const item=choice && "item" in choice ? choice.item : undefined;
  const gateway=choice && !item && !id ? choice : undefined;
  const dialog=useRef<HTMLDialogElement>(null);
  const [draft,setDraft]=useState<McpDraft|undefined>(()=>choice ? undefined :
    {type:"stdio",name:"",command:"",args:[],env:[],inherit:[]});
  const alternate=useRef<McpDraft>({type:"http",name:"",url:"",headers:[],envHeaders:[],bearer:""});
  function switchType(type:McpDraft["type"]) {
    if (!draft || draft.type===type) return;
    setDraft({...alternate.current,name:draft.name});
    alternate.current=draft;
  }
  const [original,setOriginal]=useState<McpDraft>();
  const [service,setService]=useState(choice?.name ?? "");
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  useLayoutEffect(()=>{
    const node=dialog.current!;
    node.showModal();
    return ()=>node.close();
  },[]);
  useEffect(()=>{
    const request=item ? {source:item.source,digest:item.digest} : id ? {id} : undefined;
    if (!request) return;
    let active=true;
    void api.importDraft(request).then(result=>{
      if (active) { setOriginal(result);setDraft(result); }
    }).catch(reason=>{if (active) setError(requestError(reason));});
    return ()=>{active=false;};
  },[api,item,id]);
  useLayoutEffect(()=>{if (original || !choice) dialog.current?.querySelector("input")?.focus();},[original,choice]);

  async function submit() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      if (gateway) saved(await api.connections({action:"add",host:gateway.endpoint,service:service.trim()}));
      else if (draft) {
        if (id) saved(await api.connections({action:"edit",id,draft}));
        else if (item) saved(await api.connections({action:"import",source:item.source,digest:item.digest,draft}));
        else saved(await api.connections({action:"create",draft}));
      } else return;
      close();
    } catch (reason) { setError(requestError(reason));setBusy(false); }
  }
  return <dialog ref={dialog} className="settings mcp-confirm" aria-labelledby="mcp-confirm-title"
    onCancel={event=>{event.preventDefault();if (!busy) close();}}
    onClick={event=>{if (!busy && clickedBackdrop(event)) close();}}
    onKeyDown={event=>{if (event.key==="Enter" && event.target instanceof HTMLInputElement) event.preventDefault();}}>
    <div className="actions"><h2 id="mcp-confirm-title">{choice ? t(id ? "{0} を編集" : "{0} を Dahlia に追加",choice.name) : t("MCP サーバーを追加")}</h2>
      <button type="button" disabled={busy} aria-label={t("閉じる")} onClick={close}><X/></button></div>
    {gateway && <p>Unity Gateway · {gateway.endpoint}</p>}
    <fieldset disabled={busy}>
      {!choice && <div className="mcp-type" role="group" aria-label={t("接続方式")}>
        <button type="button" aria-pressed={draft?.type==="stdio"} onClick={()=>switchType("stdio")}>{t("起動コマンド")}</button>
        <button type="button" aria-pressed={draft?.type==="http"} onClick={()=>switchType("http")}>URL</button>
      </div>}
      {gateway && <label>{t("MCP サービス名")}<input value={service} onChange={e=>setService(e.target.value)}/></label>}
      {draft && <DraftFields draft={draft} set={setDraft}/>}
      {!gateway && !draft && !error && <small>{t("読み込み中…")}</small>}
      {draft?.type==="http" && original?.type==="http" && draft.url!==original.url &&
        (draft.headers.length>0 || draft.envHeaders.length>0 || draft.bearer) &&
        <small className="mcp-warning">{t("変更後の URL にもヘッダーと認証情報が送信されます。送信先を確認してください。")}</small>}
      {item?.disabled && <small>{t("元の設定でオフ")}</small>}
      {!!item?.ignored.length && <small>{t("コピーしない設定：{0}",item.ignored.join(", "))}</small>}
      {!gateway && <small>{t("接続設定はこの Mac のキーチェーンに保存します。")}</small>}
      {id ? <small>{t("オン・オフの状態は維持されます。Bot の取り込み元として使用中の場合は再設定が必要です。")}</small> :
        <small>{t("追加時はオフです。信頼できるサーバーだけをオンにしてください。")}</small>}
    </fieldset>
    {error && <p role="alert">{error}</p>}
    <div className="actions">
      <button type="button" disabled={busy} onClick={close}>{t("キャンセル")}</button>
      <button type="button" className="primary" disabled={busy || (gateway ? !service.trim() : !draft?.name.trim() || !(draft.type==="stdio" ? draft.command : draft.url).trim())}
        onClick={()=>void submit()}>{id ? t("保存") : item ? t("Dahlia にコピー") : t("追加")}</button>
    </div>
  </dialog>;
}
