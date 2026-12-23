import { useEffect, useRef, useState, type KeyboardEvent } from "react";
import { ArrowLeft, Check, MessagesSquare, NotebookText, Search, X } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { ReferencePreview, ReferenceSource } from "../../contract/assistant";
import type { Meeting } from "../../contract/library";
import { language, translate } from "../language";
import { ChatResults } from "./ChatResults";
import { useChatSearch } from "./useChatSearch";

import type { Attachment } from "../../contract/chat-draft";
type Options={api:ChatClient; thread?:string; items:Attachment[]; meetings:boolean; disabled:boolean};
type Props=Options & {attach:(item:Attachment)=>void; close:()=>void};
type Results=Pick<Options,"api"|"thread"|"items"> & {query:string; select:(source:ReferenceSource)=>void};

function Conversations({api,thread,items,query,select}:Results) {
  const result=useChatSearch(api,{surface:"references",query});
  const hidden=new Set(items.filter(item=>item.source.kind==="thread").map(item=>item.source.id));
  const visible=result.items.filter(hit=>hit.thread!==thread && !hidden.has(hit.thread));
  return <ChatResults results={{...result,items:visible}} open={hit=>select({kind:"thread",id:hit.thread,position:hit.position})}/>;
}

function Meetings({api,items,query,select}:Results) {
  const [rows,display]=useState<Meeting[]>();
  const [error,fail]=useState("");
  useEffect(()=>{
    let active=true;
    const timer=setTimeout(()=>{
      api.search({query,surface:"references"}).then(page=>{if (active) display(page.items);},reason=>{if (active) fail(String(reason));});
    },query ? 180 : 0);
    return ()=>{active=false;clearTimeout(timer);};
  },[api,query]);
  if (error) return <p role="alert">{error}</p>;
  if (!rows?.length) return <p role="status">{rows ? translate("条件に合う会議がありません") : translate("検索中…")}</p>;
  return rows.map(meeting=><div className="reference-meeting" key={meeting.id}>
    <span><bdi>{meeting.title}</bdi><time>{new Date(meeting.created).toLocaleDateString(language())}</time></span>
    {(["summary","transcript"] as const).map(kind=><button className="quiet" type="button" key={kind}
      disabled={items.some(item=>item.source.id===meeting.id && item.source.kind===kind)} onClick={()=>select({id:meeting.id,kind})}>
      {kind==="summary" ? translate("要約") : translate("文字起こし")}</button>)}
  </div>);
}

export function referenceLabel(kind:ReferenceSource["kind"]) {
  return kind==="thread" ? translate("チャット") : kind==="summary" ? translate("要約") : translate("文字起こし");
}

function Review({api,source,attach,disabled}:{api:ChatClient; source:ReferenceSource; attach:Props["attach"]; disabled:boolean}) {
  const [preview,display]=useState<ReferencePreview>();
  const [error,fail]=useState("");
  useEffect(()=>{
    let active=true;
    api.previewReference(source).then(item=>{if (active) display(item);},reason=>{if (active) fail(String(reason));});
    return ()=>{active=false;};
  },[api,source]);
  if (error) return <p role="alert">{error}</p>;
  if (!preview) return <p role="status">{translate("読み込み中…")}</p>;
  return <div className="reference-review">
    <bdi>{preview.title}</bdi>
    <small>{referenceLabel(source.kind)} · {new Date(preview.date).toLocaleString(language())}</small>
    {preview.count && <p>{source.position ? translate("一致した発言までの {0} 件。画像は含みません。",preview.count)
      : translate("最新の発言までの {0} 件。画像は含みません。",preview.count)}
      {preview.limited && translate(" 長いため一部だけを表示・送信します。")}</p>}
    <pre className="reference-preview" tabIndex={0}>{preview.body}</pre>
    <div className="actions"><span>{translate("質問を送信するまで共有されません。")}</span>
      <button className="primary" type="button" disabled={disabled} onClick={()=>attach({source,preview})}><Check/>{translate("参照に追加")}</button>
    </div>
  </div>;
}

export function ReferencePicker({api,items,thread,meetings,disabled,attach,close}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [chat,switchTab]=useState(!meetings);
  const [query,search]=useState("");
  const [source,select]=useState<ReferenceSource>();
  const title=source ? translate("送信する内容を確認") : translate("参照を追加");
  const placeholder=chat ? translate("会話名・発言を検索") : translate("参照する会議を検索");
  useEffect(()=>{
    const current=dialog.current!;
    current.showModal();
    return ()=>current.close();
  },[]);
  useEffect(()=>{dialog.current?.querySelector<HTMLElement>(source ? ".reference-back" : "input")?.focus();},[chat,source]);
  function navigate(event:KeyboardEvent<HTMLDialogElement>) {
    if (event.nativeEvent.isComposing || source) return;
    const controls=Array.from(event.currentTarget.querySelectorAll<HTMLElement>("input,.reference-results button:enabled"));
    const index=controls.indexOf(event.target as HTMLElement);
    if (index<0) return;
    if (index===0 && event.key==="Enter") {event.preventDefault();controls[1]?.click();}
    if (event.key==="ArrowUp" || event.key==="ArrowDown") {
      event.preventDefault();controls[index+(event.key==="ArrowDown" ? 1 : -1)]?.focus();
    }
  }
  return <dialog ref={dialog} className="reference-picker" aria-label={title} onKeyDown={navigate}
    onCancel={event=>{event.preventDefault();if (source) select(undefined);else close();}}>
    <header>{source && <button className="quiet reference-back" type="button" onClick={()=>select(undefined)} aria-label={translate("戻る")}><ArrowLeft/></button>}
      <strong>{title}</strong><button className="quiet" type="button" aria-label={translate("閉じる")} onClick={close}><X/></button></header>
    {source ? <Review api={api} source={source} attach={attach} disabled={disabled}/> : <>
      {meetings && <div className="search-scopes" role="group" aria-label={translate("検索対象")}>
        <button type="button" aria-pressed={!chat} onClick={()=>switchTab(false)}><NotebookText/>{translate("ミーティング")}</button>
        <button type="button" aria-pressed={chat} onClick={()=>switchTab(true)}><MessagesSquare/>{translate("チャット")}</button>
      </div>}
      <label className="reference-query"><Search/><input type="search" autoFocus maxLength={256} placeholder={placeholder} aria-label={placeholder}
        value={query} onChange={event=>search(event.target.value)}/></label>
      <div className="reference-results">
        {chat ? <Conversations api={api} thread={thread} items={items} query={query} select={select}/>
          : <Meetings key={query} api={api} query={query} items={items} select={select}/>}
      </div>
    </>}
  </dialog>;
}
