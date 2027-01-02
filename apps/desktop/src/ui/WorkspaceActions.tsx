import { createEffect, createSignal, For, onCleanup, Show } from "solid-js";
import { Bot, ChevronRight, CircleArrowUp, MessageCircle, Mic, RotateCw, ShieldQuestion } from "@lucide/solid";
import type { Client } from "../contract/api";
import type { ChatHit } from "../contract/assistant";
import type { UpdateStatus } from "../contract/updates";
import { inboxQuery } from "./agents/inbox-query";
import { requestError } from "./language-core";
import { createTranslator } from "./language";
import { latestRequest } from "./workspace-changes";
import "./chat/review-shortcuts.css";

type Props={
  api:Pick<Client,"pendingChatReviews"|"updateStatus"|"checkForUpdates">;
  changes:EventTarget;
  visit:(chat:ChatHit)=>void;
  report:(message:string)=>void;
};

export function WorkspaceActions(props:Props) {
  const t=createTranslator();
  const {api,changes}=props;
  const reviews=inboxQuery(changes,()=>api.pendingChatReviews({}),event=>event.kind==="conversation");
  reviews.watch();
  createEffect(reviews.error,message=>{if (message) props.report(message);});
  const count=()=>reviews.data()?.length ?? 0;
  const label=()=>t("確認待ちの会話：{0}件",count());
  const id=crypto.randomUUID();
  let trigger!:HTMLButtonElement,panel!:HTMLDivElement;
  function position() {
    const rect=trigger.getBoundingClientRect();
    panel.style.top=rect.bottom+6+"px";
    panel.style.right=Math.max(12,Math.min(innerWidth-rect.right,innerWidth-panel.offsetWidth-12))+"px";
    panel.querySelector("button")?.focus({preventScroll:true});
  }

  const [status,show]=createSignal<UpdateStatus>();
  const request=latestRequest();
  const refresh=()=>request.run(()=>api.updateStatus({}),show,()=>show(undefined));
  changes.addEventListener("updateChanged",refresh);
  onCleanup(()=>{changes.removeEventListener("updateChanged",refresh);request.cancel();});
  void refresh();
  const ready=()=>status()==="ready";
  return <>
    <Show when={count()>0}>
      <button ref={trigger} class="review-shortcut electrobun-webkit-app-region-no-drag" popovertarget={id} aria-label={label()}>
        <ShieldQuestion aria-hidden="true"/><span>{t("確認待ち")}</span>{count()}
      </button>
      <div ref={panel} id={id} class="review-shortcuts electrobun-webkit-app-region-no-drag" popover="auto"
        role="group" aria-label={label()} onToggle={event=>{if (event.newState==="open") position();}}>
        <strong>{t("確認待ちの会話")}</strong>
        <For each={reviews.data()} keyed={chat=>chat.thread}>{chat=>{
          const owner=()=>chat().label || t(chat().target.scope ? "個人チャット":"新しいミーティング");
          return <button aria-description={owner()+" · "+chat().title} onClick={()=>{panel.hidePopover();props.visit(chat());}}>
            {chat().target.scope==="agent" ? <Bot/> : chat().target.scope==="personal" ? <MessageCircle/> : <Mic/>}
            <div><small><bdi>{owner()}</bdi></small><bdi>{chat().title || t("新しい会話")}</bdi></div><ChevronRight/>
          </button>;
        }}</For>
      </div>
    </Show>
    <Show when={ready() || status()==="available"}>
      <button class="app-update electrobun-webkit-app-region-no-drag" aria-label={t(ready() ? "再起動して更新":"アップデートがあります")}
        onClick={()=>void api.checkForUpdates({}).catch(reason=>props.report(requestError(reason)))}>
        {ready() ? <RotateCw/> : <CircleArrowUp/>}<span>{t(ready() ? "再起動して更新":"更新")}</span>
      </button>
    </Show>
  </>;
}
