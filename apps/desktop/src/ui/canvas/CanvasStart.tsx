import { useEffect, useRef, useState, type ReactNode } from "react";
import { MessagesSquare, PenLine, Sparkles, Workflow } from "lucide-react";
import type { ChatDestination } from "../../contract/assistant";
import type { Client } from "../../contract/api";
import { requestError, translate } from "../language";

type Props={
  api:Pick<Client,"createCanvas">; id:string; expected?:ChatDestination; label?:string; ready:boolean; disabled:boolean; draft:boolean; trashed?:boolean;
  thread?:string; live:boolean; template:ReactNode; prompt:string; edit:(prompt:string)=>void;
  openChat:(thread:string)=>void; configure:()=>void; write:()=>void; quick:()=>void;
};

export function CanvasStart({api,id,expected,label,ready,disabled,draft,trashed,thread,live,template,prompt,edit,openChat,configure,write,quick}:Props) {
  const configured=!!expected;
  const [error,setError]=useState("");
  const [pending,setPending]=useState(false);
  const active=useRef(false);
  useEffect(()=>{
    active.current=true;
    return ()=>{ active.current=false; };
  },[]);
  async function create() {
    if (pending || disabled || draft || trashed || !ready || live || thread) return;
    setPending(true);
    setError("");
    try {
      const next=await api.createCanvas({id,prompt,expected});
      if (active.current) { edit(""); openChat(next); }
    } catch (reason) { if (active.current) setError(requestError(reason)); }
    finally { if (active.current) setPending(false); }
  }
  const hint=trashed ? translate("キャンバスを作成するには、会議を復元してください。")
    : draft ? translate("会議を保存すると、チャットで図の作成を依頼できます。")
    : thread ? translate("新しいチャットで作成中です。追加の指示や中止はチャットから行えます。")
    : live ? translate("ライブで描いた図がここに表示されます。")
    : configured ? translate("新しいチャットで、会議の内容を選択中のモデルに送り、話題や決定事項を図にまとめます。")
    : translate("AI で生成するにはモデルを選びます。自分で書く場合は設定不要です。");
  return <div className="empty document-start canvas-start" data-unsaved={pending || undefined}>
    <Workflow aria-hidden/><b>{translate("キャンバスを作成")}</b>
    <p>{hint}</p>
    {thread && <button className="primary" onClick={()=>openChat(thread)}><MessagesSquare/>{translate("作成中のチャットを開く")}</button>}
    {!thread && !draft && !trashed && !live && (configured ? <form className="canvas-request" onSubmit={event=>{
      event.preventDefault(); void create();
    }}>
      <small><bdi>{label}</bdi></small>
      <textarea rows={2} disabled={disabled || pending} value={prompt} aria-label={translate("生成の追加指示")}
        placeholder={translate("例：決定事項と担当者の関係を中心に（任意）")} onChange={event=>edit(event.target.value)}/>
      <div className="canvas-submit">
        <button type="button" disabled={disabled || pending || !ready} onClick={quick}>{translate("チャットを使わずに生成")}</button>
        <button className="primary" disabled={disabled || pending || !ready}><Sparkles aria-hidden/>{pending ? translate("チャットを開いています…") : translate("チャットで作成")}</button>
      </div>
    </form> : <button className="primary" onClick={configure}><Sparkles/>{translate("AI を設定")}</button>)}
    {error && <p role="alert">{error}</p>}
    {!trashed && !pending && <div className="actions">{template}
      <button disabled={disabled} onClick={write}><PenLine/>{translate("自分で書く")}</button>
    </div>}
  </div>;
}
