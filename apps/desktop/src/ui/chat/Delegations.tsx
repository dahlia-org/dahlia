import { createEffect, createMemo, createSignal, Show, untrack } from "solid-js";
import { ChevronLeft, ChevronRight, CircleStop, GitBranch, History, X } from "@lucide/solid";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import type { Thread } from "../../contract/assistant";
import { delegationActive, notificationActive, type Delegation, type DelegationCard, type DelegationPage } from "../../contract/delegations";
import { CopyButton } from "../CopyButton";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { modelLabel } from "../reasoning";
import { date } from "../time";
import { delegationState } from "./DelegationReview";
import { MessageText } from "./MessageText";
import { RequestGroup, RequestTime } from "./RequestGroup";
import "./delegations.css";

type Context={
  api:Pick<ChatClient,"delegationPage"|"delegationDetails"|"delegationResult"|"stopDelegation"|"copyChatText"|"openAgentLink"|"showCanvas">;
  address:ChatAddress;
};
type Task=Context & {item:DelegationCard};
const active=(item:DelegationCard)=>delegationActive(item) || notificationActive(item);

function Stop(props:Task) {
  const t=createTranslator();
  const [pending,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  const sharing=()=>notificationActive(props.item);
  const summarizing=()=>props.item.delivery==="relaying";
  async function cancel() {
    if (pending() || !active(props.item)) return;
    lock(true);fail("");
    try {await props.api.stopDelegation({...props.address,task:props.item.id,notification:sharing()});}
    catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  return <>
    <button class="quiet helper-stop" disabled={pending()} onClick={cancel}
      aria-label={t(summarizing() ? "{0} の結果の整理を中止" : sharing() ? "{0} の自動共有を停止" : "{0} の依頼を中止",props.item.title)}>
      <CircleStop/>{t(summarizing() ? "整理を中止" : sharing() ? "共有を停止" : "中止")}</button>
    <Show when={error()}><p role="alert">{error()}</p></Show>
  </>;
}

function State(props:{item:DelegationCard}) {
  return <><span role="status">{delegationState(props.item)}</span><RequestTime item={props.item}/></>;
}

function Answer(props:Context & {item:Delegation}) {
  const t=createTranslator();
  const [result,display]=createSignal({page:0,text:untrack(()=>props.item.excerpt!)});
  const [pending,lock]=createSignal(false);
  const [error,fail]=createSignal<{page:number;message:string}>();
  let section!:HTMLElement;
  async function move(page:number) {
    if (pending() || page<0 || page>=props.item.answerPages) return;
    lock(true);fail(undefined);
    try {
      const text=page ? await props.api.delegationResult({...props.address,task:props.item.id,page}) : props.item.excerpt!;
      if (section.isConnected) {display({page,text});section.scrollIntoView({block:"start"});}
    } catch (reason) {fail({page,message:requestError(reason)});}
    finally {lock(false);}
  }
  return <section class="helper-answer" ref={section} aria-label={t("ヘルパーの回答")} aria-busy={pending() ? "true" : "false"}>
    <div class="helper-answer-heading">
      <small>{t("ヘルパーの回答")}</small>
      <Show when={props.item.truncated}><nav aria-label={t("ヘルパーの回答")}>
        <button class="quiet" disabled={pending() || !result().page} onClick={()=>move(result().page-1)} aria-label={t("前のページ")}><ChevronLeft/></button>
        <span role="status">{pending() ? t("読み込み中…") : (result().page+1)+" / "+props.item.answerPages}</span>
        <button class="quiet" disabled={pending() || result().page+1>=props.item.answerPages} onClick={()=>move(result().page+1)} aria-label={t("次のページ")}><ChevronRight/></button>
      </nav></Show>
      <Show when={result().text} keyed>{text=><CopyButton label={t(props.item.truncated ? "このページをコピー" : "回答をコピー")} write={()=>props.api.copyChatText({text})}/>}</Show>
    </div>
    <Show when={error()}>{problem=><div role="alert">{problem().message} <button class="quiet" onClick={()=>move(problem().page)}>{t("再試行")}</button></div>}</Show>
    <Show when={props.item.truncated} fallback={<MessageText api={props.api} text={result().text}/>}>
      <p dir="auto">{result().text}</p><small>{t("続きを読んでもモデルには送信されません。")}</small>
    </Show>
  </section>;
}

export function DelegationReader(props:Task & {parent?:Thread;openParent?:()=>void;close:()=>void}) {
  const t=createTranslator();
  const [detail,display]=createSignal<Delegation>();
  const [error,fail]=createSignal("");
  const [revision,retry]=createSignal(0);
  let dialog!:HTMLDialogElement;
  const current=()=>detail() ?? props.item;
  const refresh=createMemo(()=>active(props.item) ? props.parent : undefined);
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  createEffect(()=>({parent:refresh(),revision:revision(),input:{...props.address,task:props.item.id}}),({input})=>{
    let live=true;
    void props.api.delegationDetails(input).then(value=>{
      if (live) {display(value);fail("");}
    },reason=>{if (live) fail(requestError(reason));});
    return ()=>{live=false;};
  });
  return <dialog class="helper-reader" ref={dialog} aria-label={props.item.title} onCancel={props.close}>
    <div class="helper-path">
      <button class="quiet helper-back" onClick={props.openParent ?? props.close} aria-label={t("依頼元の会話を開く")}>
        <ChevronLeft/><bdi>{props.parent?.title || t("依頼元の会話を開く")}</bdi>
      </button>
      <ChevronRight/><span><GitBranch/>{t("ヘルパーへの依頼")}</span>
      <button class="quiet" onClick={props.close} aria-label={t("閉じる")}><X/></button>
    </div>
    <div class="helper-detail" tabindex={0}>
      <h2 dir="auto">{props.item.title}</h2>
      <div class="helper-state" data-active={active(current()) || undefined} data-status={current().status}>
        <State item={current()}/>
        <Show when={detail()}>{item=><bdi>{modelLabel(item())}</bdi>}</Show>
        <Show when={active(current()) && !error()}><Stop {...props} item={current()}/></Show>
      </div>
      <Show when={!error()} fallback={<div role="alert">{error()} <button class="quiet" onClick={()=>{fail("");retry(n=>n+1);}}>{t("再試行")}</button></div>}>
        <Show when={detail()} fallback={<small role="status">{t("読み込み中…")}</small>}>{item=><>
          <small>{t("依頼内容")} · <time>{date(item().created)}</time></small>
          <p class="helper-prompt" dir="auto">{item().prompt}</p>
          <Show when={item().summary}><small>{t("結果の要約")}</small><p dir="auto">{item().summary}</p></Show>
          <Show when={item().excerpt}><Answer api={props.api} address={props.address} item={item()}/></Show>
          <Show when={item().status==="interrupted"}><p>{t("自動で再送していません。必要なら新たに依頼してください。")}</p></Show>
          <Show when={item().status==="failed"}><p>{t("回答を取得できませんでした。接続とモデルを確認してください。")}</p></Show>
        </>}</Show>
      </Show>
    </div>
  </dialog>;
}

export function Delegations(props:Context & {latest?:DelegationPage;history?:boolean;open:(item:DelegationCard)=>void}) {
  const t=createTranslator();
  return <RequestGroup className={props.latest ? "helper-activity" : "helper-branch"} title={t(props.history ? "ヘルパーの履歴" : "ヘルパーへの依頼")}
    direction={props.history || !props.latest ? "history" : "outgoing"} icon={props.history ? <History/> : <GitBranch/>}
    initial={props.latest ? undefined : ()=>props.api.delegationPage(props.address)} latest={props.latest} active={delegationActive} address={props.address} read={props.api.delegationPage} keyFor={item=>item.id}>
    {item=>
      <div class="helper-row" data-status={item().status} data-active={active(item()) || undefined}>
        <div class="related-line">
          <button class="quiet related-open helper-open" data-helper={item().id} aria-haspopup="dialog"
            onClick={event=>{event.currentTarget.focus({preventScroll:true});props.open(item());}}>
            <span class="related-info"><bdi>{item().title}</bdi><bdi class="helper-preview" dir="auto" aria-description={item().summary ?? undefined}>{item().prompt}</bdi></span>
            <span class="related-state"><State item={item()}/></span><ChevronRight/>
          </button>
          <Show when={active(item())}><Stop api={props.api} address={props.address} item={item()}/></Show>
        </div>
      </div>}
  </RequestGroup>;
}
