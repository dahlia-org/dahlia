import { ArrowUpRight, Check, CircleCheck, Send, Sparkles } from "@lucide/solid";
import { createSignal, Show, untrack } from "solid-js";
import type { AgentIdentity } from "../../contract/assistant";
import type { Client } from "../../contract/api";
import { itemLimits, type InboxItem, type ItemDecision } from "../../contract/inbox-items";
import { Confirm } from "../ConfirmButton";
import { createLanguage, createRequestError, createTranslator } from "../language";
import type { AgentPlace } from "../navigation";
import { date } from "../time";
import { AgentAvatar } from "./AgentAvatar";
import { noticeLabel } from "./task-label";

export function createReply(key:string) {
  let initial="";
  try {initial=window.sessionStorage.getItem(key) ?? "";} catch {}
  const [prompt,write]=createSignal(initial);
  const [error,fail]=createRequestError();
  const [busy,lock]=createSignal(false);
  function edit(value:string) {
    write(value);
    try {
      if (value) window.sessionStorage.setItem(key,value);
      else window.sessionStorage.removeItem(key);
      fail("");
    } catch {fail("下書きを一時保存できません。画面を離れる前にコピーしてください。");}
  }
  let pending=false;
  async function run(action:()=>Promise<void>) {
    if (pending) return;
    pending=true;lock(true);fail("");
    try {await action();}
    catch (reason) {fail(reason);}
    finally {pending=false;lock(false);}
  }
  return {prompt,edit,error,busy,run};
}

export function ReplyEditor(props:{question:boolean;disabled:boolean;send:(prompt:string)=>void;cancel?:()=>void;
  prompt:string;edit:(prompt:string)=>void;maxLength?:number}) {
  const t=createTranslator();
  let field!:HTMLTextAreaElement;
  const label=()=>t(props.question ? "回答を送信":"追加で依頼");
  return <form data-unsaved={!!props.prompt || undefined} onSubmit={event=>{
    event.preventDefault();
    if (!props.disabled && !field.dataset.composing && props.prompt.trim()) props.send(props.prompt);
  }}>
    <textarea ref={field} rows={2} autofocus={!props.question} aria-label={label()} maxlength={props.maxLength ?? 32000}
      value={props.prompt} disabled={props.disabled} placeholder={t("Enter で送信、Shift + Enter で改行")}
      onCompositionStart={()=>{field.dataset.composing="true";}}
      onCompositionEnd={()=>{delete field.dataset.composing;if (field.value!==props.prompt) props.edit(field.value);}}
      onBlur={()=>{if (field.dataset.composing) {delete field.dataset.composing;field.value=props.prompt;}}}
      onInput={event=>{if (!field.dataset.composing && !event.isComposing) props.edit(field.value);}}
      onKeyDown={event=>{
        if (event.defaultPrevented || event.key!=="Enter" || event.shiftKey || field.dataset.composing || event.isComposing || event.keyCode===229) return;
        event.preventDefault();
        if (!event.repeat) event.currentTarget.form?.requestSubmit();
      }}/>
    {!props.question && <button type="button" disabled={props.disabled} class="quiet" onClick={()=>props.cancel?.()}>{t("キャンセル")}</button>}
    <button type="submit" class="primary" disabled={!props.prompt.trim() || props.disabled} aria-label={label()}><Send/></button>
  </form>;
}

export function Dismiss(props:{prompt:string;disabled:boolean;run:()=>void}) {
  const t=createTranslator();
  return <Show when={props.prompt} fallback={<button disabled={props.disabled} onClick={props.run}>{t("見送る")}</button>}>
    <Confirm label={t("見送る")} disabled={props.disabled} run={props.run} message={t("入力中の回答を破棄して見送りますか？")}/>
  </Show>;
}

export function ItemRow(props:{api:Pick<Client,"decideItem">;item:InboxItem;sender?:AgentIdentity;visit:(place:AgentPlace)=>void;openAgent:(id:string)=>void}) {
  const item=untrack(()=>props.item);
  const {id,agent,revision,kind}=item;
  const t=createTranslator(),language=createLanguage();
  const {prompt,edit,busy,error,run}=createReply(`item-reply:${agent}:${id}:${revision}`);
  const open=item.status==="open";
  const target={id,agent,revision};
  const decide=(input:ItemDecision)=>run(async()=>{await props.api.decideItem(input);edit("");});
  const result=item.status==="dismissed" ? "見送り済み" : kind==="report" ? "確認済み" : kind==="question" ? "回答済み" : "採用済み";
  return <article class="agent-task inbox-item" data-notice={kind} data-open={String(open)} aria-label={item.title}>
    <div class="agent-task-meta">
      {props.sender && <button class="quiet" onClick={()=>props.openAgent(agent)}>
        <AgentAvatar agent={props.sender!}/><bdi>{props.sender?.name}</bdi></button>}
      <span class="task-badge">{(language(),noticeLabel(kind))}</span>
      {!open && <span>{t(result)}</span>}
      <time datetime={new Date(item.created).toISOString()}>{(language(),date(item.created))}</time>
    </div>
    <h3 dir="auto">{item.title}</h3>
    {item.body && <p dir="auto">{item.body}</p>}
    {!open && kind==="question" && item.answer && <p class="item-answer" dir="auto">{item.answer}</p>}
    {open && kind==="question" && <div class="task-response">
      {!!item.options.length && <div class="item-choices" role="group" aria-label={t("回答の候補")}>
        {item.options.map((option,index)=><button disabled={busy()} aria-pressed={option===prompt() ? "true":"false"}
          onClick={()=>edit(option===prompt() ? "" : option)}>
          <bdi>{option}</bdi>{item.recommended===index && <small><Sparkles/>{t("おすすめ")}</small>}
        </button>)}
      </div>}
      <ReplyEditor question prompt={prompt()} edit={edit} disabled={busy()} maxLength={itemLimits.body}
        send={answer=>void decide({...target,action:"answer",answer})}/>
    </div>}
    {error() && <p role="alert">{error()}</p>}
    {open && kind!=="report" && <small>{t(kind==="question" ? "回答はこの Bot に届きます。タスクは自動で実行しません。" : "採用するとこの Bot に伝わります。タスクは自動で実行しません。")}</small>}
    {(props.item.thread || open) && <div class="actions">
      <Show when={props.item.thread}>{thread=><button class="quiet" onClick={()=>props.visit({page:"ai",agent,thread:thread()})}>
        {t("関連するタスクを開く")}<ArrowUpRight/></button>}</Show>
      {open && kind!=="report" && <Dismiss prompt={prompt()} disabled={busy()} run={()=>void decide({...target,action:"dismiss"})}/>}
      {open && kind==="suggestion" && <button class="primary" disabled={busy()} onClick={()=>void decide({...target,action:"accept"})}><Check/>{t("採用する")}</button>}
      {open && kind==="report" && <button disabled={busy()} onClick={()=>void decide({...target,action:"acknowledge"})}><CircleCheck/>{t("確認しました")}</button>}
    </div>}
  </article>;
}
