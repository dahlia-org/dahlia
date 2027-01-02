import { createEffect, createSignal, For, Show, untrack } from "solid-js";
import type { JSX } from "@solidjs/web";
import { ChevronDown, ChevronLeft, ChevronRight } from "@lucide/solid";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ThreadRun } from "../../contract/thread-runs";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { date, replyTime } from "../time";
import { Elapsed } from "./WorkLog";
import "./thread-activity.css";

export function RequestTime(props:{item:Pick<ThreadRun,"created"|"finished"|"started"|"status">}) {
  const time=()=>props.item.status==="queued" ? props.item.created : props.item.finished;
  return <>
    <Show when={props.item.status==="running" && props.item.started!==null}
      fallback={<Show when={time()!==null}><time aria-description={date(time()!)}>{replyTime(time()!,Date.now())}</time></Show>}>
      <Elapsed start={props.item.started!}/>
    </Show>
  </>;
}

type Page<T>={items:T[];next?:string};
type Props<T>={
  title:string;icon:JSX.Element;className?:string;direction:"incoming"|"outgoing"|"history";
  address:ChatAddress;latest?:Page<T>;initial?:()=>Promise<Page<T>>;active:(item:T)=>boolean;keyFor:(item:T)=>string;
  read?:(input:ChatAddress & {before:string})=>Promise<Page<T>>;
  children:(item:()=>T)=>JSX.Element;
};

export function RequestGroup<T>(props:Props<T>) {
  const t=createTranslator();
  const [open,expand]=createSignal(untrack(()=>props.direction!=="history" && !!props.latest && (props.latest.items.length<=2 || props.latest.items.some(props.active))));
  const [cursors,move]=createSignal<string[]>([]);
  const [loaded,display]=createSignal<Page<T>>();
  const [error,fail]=createSignal("");
  const [revision,retry]=createSignal(0);
  const page=()=>cursors().length ? loaded() : props.latest ?? loaded();
  const running=()=>page()?.items.filter(props.active).length;
  const region=crypto.randomUUID();
  createEffect(()=>[open(),cursors().at(-1),revision()] as const,([visible,before])=>{
    display(undefined);fail("");
    if (!visible) return;
    const request=untrack(()=>before ? props.read?.({...props.address,before}) : props.initial?.());
    if (!request) return;
    let live=true;
    void request.then(value=>{
      if (live) display(value);
    },reason=>{if (live) fail(requestError(reason));});
    return ()=>{live=false;};
  });
  return <section class={props.className ? "related-chats "+props.className : "related-chats"} aria-label={props.title} data-direction={props.direction}>
    <div class="related-head">
      <button class="quiet related-toggle" aria-controls={region} aria-expanded={open() ? "true" : "false"} onClick={()=>expand(!open())}>
        {props.icon}<span class="related-label">{props.title}</span>
        <Show when={props.direction==="outgoing" && props.latest && props.latest.items.length>1}><span class="related-count">{props.latest?.items.length}</span></Show>
        <Show when={running() && (open() || props.direction!=="history")}><span class="related-active">{t("進行中 {0} 件",running()!)}</span></Show><ChevronDown/>
      </button>
      <Show when={open() && (props.read && (cursors().length || page()?.next))}><nav aria-label={props.title}>
        <button class="quiet" aria-label={t("前のページ")} disabled={!cursors().length} onClick={()=>move(values=>values.slice(0,-1))}><ChevronLeft/></button>
        {cursors().length+1}
        <button class="quiet" aria-label={t("次のページ")} disabled={!page()?.next} onClick={()=>move([...cursors(),page()!.next!])}><ChevronRight/></button>
      </nav></Show>
    </div>
    <div id={region} hidden={!open()}>
      <Show when={error()}><p role="alert">{error()} <button onClick={()=>retry(n=>n+1)}>{t("再試行")}</button></p></Show>
      <Show when={open() && !error() && !page()}><small role="status">{t("読み込み中…")}</small></Show>
      <For each={open() ? page()?.items : undefined} keyed={props.keyFor}>{props.children}</For>
    </div>
  </section>;
}
