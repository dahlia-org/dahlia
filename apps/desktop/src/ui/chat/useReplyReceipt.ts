import { useEffect, useRef } from "react";
import type { ChatTarget, Conversation } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import { readableFraction, replyReceipt } from "./reply-receipt";

export function useReplyReceipt(api:Pick<ChatClient,"markChatRead">,{id,scope}:ChatTarget,thread:string|undefined,reply:Conversation["visibleReply"]) {
  const article=useRef<HTMLElement>(null);
  const attempt=reply?.attempt;
  useEffect(()=>{
    const element=article.current;
    if (!element || !thread || !attempt) return;
    const log=element.closest('[role="log"]');
    if (!log) return;
    let visible=false;
    const receipt=replyReceipt(()=>visible && element.isConnected && article.current===element && !element.closest("[inert]") &&
      document.visibilityState==="visible" && document.hasFocus() && !document.querySelector("dialog:modal"),
      ()=>api.markChatRead({id,scope,thread,attempt}));
    let observer:IntersectionObserver|undefined;
    const measure=()=>{
      const threshold=readableFraction(element.getBoundingClientRect().height,Math.min(log.clientHeight,innerHeight));
      if (observer?.thresholds[0]===threshold) return;
      observer?.disconnect();
      visible=false;
      receipt.refresh();
      observer=new IntersectionObserver((entries,current)=>{
        if (current!==observer) return;
        const entry=entries.at(-1);
        visible=!!entry?.isIntersecting && entry.intersectionRect.height>0 && entry.intersectionRect.width>0 &&
          entry.intersectionRatio>=threshold;
        receipt.refresh();
      },{threshold});
      observer.observe(element);
    };
    const resize=new ResizeObserver(measure);
    resize.observe(element);
    resize.observe(log);
    const events=new AbortController();
    const options={signal:events.signal};
    window.addEventListener("resize",measure,options);
    window.addEventListener("focus",receipt.refresh,options);
    window.addEventListener("blur",receipt.refresh,options);
    document.addEventListener("visibilitychange",receipt.refresh,options);
    document.addEventListener("close",receipt.refresh,{...options,capture:true});
    document.addEventListener("focusin",receipt.refresh,options);
    return ()=>{
      receipt.dispose();
      events.abort();
      resize.disconnect();
      observer?.disconnect();
    };
  },[api,id,scope,thread,attempt,reply?.index]);
  return article;
}
