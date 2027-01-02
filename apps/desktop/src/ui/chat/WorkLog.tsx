import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { Brain, ChevronDown, Wrench } from "@lucide/solid";
import { thinkingStep, type ChatOperation, type ChatWork, type OperationPage } from "../../contract/chat-work";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import type { DisplayMessage } from "../../contract/assistant";
import { language, requestError } from "../language-core";
import { createTranslator } from "../language";
import { date, elapsed } from "../time";
import { clocks } from "../visible-clock";
import { operationFields, operationName, operationStatus } from "./operation-labels";
import { runStatus, type RunState } from "./run-status";
import "./work-log.css";

type Props={
  api:Pick<ChatClient,"chatOperations">;address:ChatAddress;attempt:string;count:number;
  revision?:number;work?:ChatWork;answer?:DisplayMessage;noticeStarted?:number;
};

export function Elapsed(props:{start:number}) {
  const clock=clocks.second;
  const [now,setNow]=createSignal(clock.read());
  onCleanup(clock.subscribe(()=>setNow(clock.read())));
  return <time role="timer" aria-description={date(props.start)}>{elapsed(now()-props.start)}</time>;
}

export function RunStatus(props:RunState) {
  const t=createTranslator();
  const label=createMemo(()=>runStatus(props));
  return <div class="chat-running">
    <Show when={props.agent}><bdi>{props.agent}</bdi></Show>
    <span role="status" class={label() ? undefined : "sr-only"}>{label() ?? t("生成中…")}</span>
    <Show when={props.started!==undefined}><span class="run-time"><Elapsed start={props.started!}/></span></Show>
  </div>;
}

function Operation(props:{item:ChatOperation;live:boolean;answer?:DisplayMessage}) {
  const t=createTranslator();
  const item=()=>props.item;
  const thinking=()=>item().name===thinkingStep;
  const time=()=>item().started ?? props.answer?.created;
  const label=()=>thinking() ? t(item().status==="running" ? "思考中" : "思考") : operationName(item().name);
  const heading=()=><>
    <Show when={thinking()} fallback={<Wrench aria-hidden="true"/>}><Brain aria-hidden="true"/></Show><span>{label()}</span>
    <Show when={item().status!=="completed" && !(thinking() && item().status==="running")}><small>{operationStatus(item().status)}</small></Show>
    <Show when={time()!==undefined}><time class="work-clock" aria-description={date(time()!)}>
      {new Date(time()!).toLocaleTimeString(language(),{hour:"2-digit",minute:"2-digit",hourCycle:"h23"})}
    </time></Show>
  </>;
  return <Show when={!thinking() || item().excerpt || props.answer}
    fallback={<div class="thinking-step" data-state={item().status}>{heading()}</div>}>
    <details class="chat-operation" data-state={item().status} open={props.live && !thinking()}>
      <summary onMouseDown={event=>event.preventDefault()}>{heading()}<Show when={!thinking()}><ChevronDown aria-hidden="true"/></Show></summary>
      <div class="operation-info" tabindex={0} role="group" aria-label={label()}>
        <Show when={!thinking()}><code>{item().name}</code></Show>
        <Show when={item().input}>{fields=><p><b>{t("引数")}</b>{operationFields(fields())}</p>}</Show>
        <Show when={item().output}>{fields=><p><b>{t("結果")}</b>{operationFields(fields())}</p>}</Show>
        <Show when={item().excerpt}><p class="operation-excerpt" dir="auto">{item().excerpt}{item().truncated && "…"}</p></Show>
        <Show when={item().truncated}><small>{t("先頭のみ表示しています。")}</small></Show>
        <Show when={thinking() && !item().excerpt}><p class="operation-excerpt" dir="auto"><b>{t("最終回答")}</b>{props.answer?.body}</p></Show>
        <Show when={!thinking() && !item().input && !item().output && !item().excerpt}><p>{t("この操作は名前と状態だけを記録します。")}</p></Show>
      </div>
    </details>
  </Show>;
}

function OperationList(props:Props) {
  const t=createTranslator();
  const [before,move]=createSignal<number>();
  const [page,display]=createSignal<OperationPage>();
  const [error,fail]=createSignal("");
  const [attempt,retry]=createSignal(0);
  createEffect(()=>[props.attempt,before(),props.revision,attempt()] as const,([id,cursor])=>{
    let current=true;
    void props.api.chatOperations({...props.address,attempt:id,before:cursor}).then(value=>{
      if (current) {display(value);fail("");}
    },reason=>{if (current) fail(requestError(reason));});
    return ()=>{current=false;};
  });
  function navigate(cursor?:number) {display(undefined);move(cursor);}
  return <Show when={!error()} fallback={<div role="alert">{error()} <button class="quiet" onClick={()=>{fail("");retry(n=>n+1);}}>{t("再試行")}</button></div>}>
    <Show when={page()} fallback={<small role="status">{t("読み込み中…")}</small>}>{data=>
      <div class="operation-list">
        <Show when={data().before || before()}><nav>
          <button class="quiet" disabled={!data().before} onClick={()=>navigate(data().before)}>{t("古い操作")}</button>
          <button class="quiet" disabled={!data().nextBefore} onClick={()=>navigate(data().nextBefore)}>{t("新しい操作")}</button>
          <Show when={before() && props.revision!==undefined}><button class="quiet" onClick={()=>navigate()}>{t("最新の操作")}</button></Show>
        </nav></Show>
        <For each={data().items} keyed={item=>item.position}>{item=>
          <Operation item={item()} live={props.revision!==undefined} answer={props.answer}/>}
        </For>
      </div>}
    </Show>
  </Show>;
}

const unfinished={cancelled:"生成を中止",interrupted:"実行を中断",failed:"回答に失敗"} as const;

export function WorkLog(props:Props) {
  const t=createTranslator();
  const [open,expand]=createSignal(untrack(()=>!props.answer && props.noticeStarted===undefined));
  const region=crypto.randomUUID();
  const duration=()=>props.work?.status==="answered" ? props.work.duration : undefined;
  const status=()=>props.work?.status;
  const content=()=><>
    <Show when={status()} keyed>{value=>value!=="answered" && <span>{t(unfinished[value])}</span>}</Show>
    <Show when={duration()!==undefined}><span class="work-duration">{duration()!<1000 ? t("1 秒未満で完了") : t("{0} 秒で完了",Math.round(duration()!/1000))}</span></Show>
    <Show when={props.count}><span class="work-count">{duration()===undefined && t("操作 {0} 件",props.count)}<ChevronDown aria-hidden="true"/></span></Show>
  </>;
  return <div class="work-log" data-state={status() ?? "running"}>
    <div class="work-heading">
      <Show when={props.count} fallback={<div class="work-label">{content()}</div>}>
        <button class="quiet work-toggle" aria-description={t("操作 {0} 件",props.count)} aria-expanded={open() ? "true" : "false"} aria-controls={region}
          onMouseDown={event=>event.preventDefault()} onClick={()=>expand(!open())}>{content()}</button>
      </Show>
      <Show when={props.noticeStarted!==undefined}><time datetime={new Date(props.noticeStarted!).toISOString()}>{date(props.noticeStarted!)}</time></Show>
    </div>
    <div id={region} hidden={!open()}><Show when={open() && props.count}><OperationList {...props}/></Show></div>
  </div>;
}
