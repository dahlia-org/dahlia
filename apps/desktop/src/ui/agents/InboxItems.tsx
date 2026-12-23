import { useState, type ReactNode } from "react";
import { ArrowUpRight, Check, ChevronDown, CircleCheck, Sparkles } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { itemLimits, type InboxItem, type ItemDecision, type ItemQuery } from "../../contract/inbox-items";
import { ConfirmButton } from "../ConfirmButton";
import { language, requestError, translate } from "../language";
import type { AgentPlace } from "../navigation";
import { AgentAvatar } from "./AgentAvatar";
import { useInboxItems } from "./useInboxItems";
import { ReplyEditor } from "./ReplyEditor";
import { noticeLabel } from "./task-label";
import { useReplyDraft } from "./useReplyDraft";
import "./inbox-items.css";

type Props={api:Client; changes:EventTarget; directory:Map<string,Agent>; visit:(place:AgentPlace)=>void};
type RowProps=Pick<Props,"api"|"visit"> & {item:InboxItem; sender?:Agent};

function InboxRow({api,visit,item,sender}:RowProps) {
  const {id,agent,revision,kind,thread}=item;
  const [busy,setBusy]=useState(false);
  const [error,fail]=useState("");
  const {prompt,edit,draftError}=useReplyDraft(`item-reply:${agent}:${id}:${revision}`);
  const open=item.status==="open";
  const target={id,agent,revision};
  async function decide(input:ItemDecision) {
    if (busy) return;
    setBusy(true);fail("");
    try { await api.decideItem(input);edit(""); }
    catch (reason) { fail(requestError(reason));setBusy(false); }
  }
  const dismiss=()=>decide({...target,action:"dismiss"});
  const result=item.status==="dismissed" ? "見送り済み" : kind==="report" ? "確認済み" : kind==="question" ? "回答済み" : "採用済み";
  return <article className="agent-task inbox-item" data-notice={kind} data-open={open} aria-label={item.title}>
    <div className="agent-task-meta">
      {sender && <button className="quiet" aria-description={sender.name} onClick={()=>visit({page:"ai",agent})}>
        <AgentAvatar profile={sender}/><bdi>{sender.name}</bdi>
      </button>}
      <span className="task-badge">{noticeLabel(kind)}</span>
      {!open && <span>{translate(result)}</span>}
      <time dateTime={new Date(item.created).toISOString()}>{new Date(item.created).toLocaleString(language(),{dateStyle:"medium",timeStyle:"short"})}</time>
    </div>
    <h3 dir="auto">{item.title}</h3>
    {item.body && <p dir="auto">{item.body}</p>}
    {!open && kind==="question" && item.answer && <p className="item-answer" dir="auto">{item.answer}</p>}
    {open && kind==="question" && <div className="task-response">
      {!!item.options.length && <div className="item-choices" role="group" aria-label={translate("回答の候補")}>
        {item.options.map((option,index)=><button key={option} disabled={busy} aria-pressed={option===prompt}
          onClick={()=>edit(option===prompt ? "" : option)}>
          <bdi>{option}</bdi>{item.recommended===index && <small><Sparkles/>{translate("おすすめ")}</small>}
        </button>)}
      </div>}
      <ReplyEditor question prompt={prompt} edit={edit} disabled={busy} maxLength={itemLimits.body}
        send={answer=>decide({...target,action:"answer",answer})}/>
    </div>}
    {(error || draftError) && <p role="alert">{error || draftError}</p>}
    {open && kind!=="report" && <small>{translate(kind==="question" ? "回答はこの Agent に届きます。タスクは自動で実行しません。" : "採用するとこの Agent に伝わります。タスクは自動で実行しません。")}</small>}
    {(thread || open) && <div className="actions">
      {thread && <button className="quiet" onClick={()=>visit({page:"ai",agent,thread})}>{translate("関連するタスクを開く")}<ArrowUpRight/></button>}
      {open && kind!=="report" && (prompt ? <ConfirmButton label={translate("見送る")} disabled={busy} accept={dismiss}
        message={translate("入力中の回答を破棄して見送りますか？")}/> : <button disabled={busy} onClick={dismiss}>{translate("見送る")}</button>)}
      {open && kind==="suggestion" && <button className="primary" disabled={busy} onClick={()=>decide({...target,action:"accept"})}><Check/>{translate("採用する")}</button>}
      {open && kind==="report" && <button disabled={busy} onClick={()=>decide({...target,action:"acknowledge"})}><CircleCheck/>{translate("確認しました")}</button>}
    </div>}
  </article>;
}

type ItemsProps=Props & Omit<ItemQuery,"before"> & {empty?:ReactNode};

export function InboxItems({agent,resolved,empty,api,changes,directory,visit}:ItemsProps) {
  const {page,error,loading,retry,more}=useInboxItems(api,changes,{agent,resolved});
  if (!error && page && !page.items.length) return empty ?? null;
  return <>
    <h3 className="inbox-group">{translate(resolved ? "対応済み" : "確認待ち")}</h3>
    {!page && loading && <p role="status">{translate("読み込み中…")}</p>}
    {page?.items.map(item=><InboxRow key={`${item.id}:${item.revision}`} api={api} visit={visit} item={item} sender={directory.get(item.agent)}/>)}
    {error ? <p role="alert">{requestError(error)}<button onClick={retry}>{translate("再試行")}</button></p>
      : page?.next && <button className="quiet item-more" disabled={loading} onClick={more}><ChevronDown/>{translate(loading ? "読み込み中…" : "さらに読み込む")}</button>}
  </>;
}
