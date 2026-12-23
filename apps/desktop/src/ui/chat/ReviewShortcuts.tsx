import { useEffect, useEffectEvent, useId, useRef, useState } from "react";
import { Bot, ChevronRight, MessageCircle, Mic, ShieldQuestion } from "lucide-react";
import type { Client } from "../../contract/api";
import type { ChatHit } from "../../contract/assistant";
import { translate } from "../language";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import "./review-shortcuts.css";

type Props={api:Pick<Client,"pendingChatReviews">; changes:EventTarget; visit:(chat:ChatHit)=>void; report:(error:string)=>void};

export function ReviewShortcuts({api,changes,visit,report}:Props) {
  const [chats,setChats]=useState<ChatHit[]>([]);
  const panel=useRef<HTMLDivElement>(null);
  const trigger=useRef<HTMLButtonElement>(null);
  const id=useId();
  const failed=useEffectEvent((reason:unknown)=>report(String(reason)));
  useEffect(()=>{
    const request=latestRequest();
    const load=()=>request.run(()=>api.pendingChatReviews({}),setChats,failed);
    const unsubscribe=observeWorkspace(changes,change=>{
      if (change.kind==="conversation") void load();
    });
    void load();
    return ()=>{unsubscribe(); request.cancel();};
  },[api,changes]);
  if (!chats.length) return null;
  const label=translate("確認待ちの会話：{0}件",chats.length);
  function open(element:HTMLDivElement) {
    const rect=trigger.current!.getBoundingClientRect();
    element.style.top=`${rect.bottom+6}px`;
    element.style.right=`${Math.max(12,Math.min(innerWidth-rect.right,innerWidth-element.offsetWidth-12))}px`;
    element.querySelector("button")?.focus({preventScroll:true});
  }
  return <>
    <button className="review-shortcut electrobun-webkit-app-region-no-drag" ref={trigger} popoverTarget={id}
      aria-label={label}><ShieldQuestion aria-hidden/><span>{translate("確認待ち")}</span>{chats.length}</button>
    <div className="review-shortcuts electrobun-webkit-app-region-no-drag" id={id} ref={panel} popover="auto"
      role="group" aria-label={label} onToggle={event=>{if (event.newState==="open") open(event.currentTarget);}}>
      <strong>{translate("確認待ちの会話")}</strong>
      {chats.map(chat=>{
        const Icon=chat.target.scope==="agent" ? Bot : chat.target.scope==="personal" ? MessageCircle : Mic;
        const owner=chat.label || translate(chat.target.scope ? "個人チャット" : "新しいミーティング");
        return <button key={chat.thread} aria-description={`${owner} · ${chat.title}`} onClick={()=>{
          panel.current?.hidePopover();
          visit(chat);
        }}>
          <Icon aria-hidden/><div><small><bdi>{owner}</bdi></small><bdi>{chat.title || translate("新しい会話")}</bdi></div><ChevronRight aria-hidden/>
        </button>;
      })}
    </div>
  </>;
}
