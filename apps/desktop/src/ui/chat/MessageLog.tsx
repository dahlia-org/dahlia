import { Fragment, useCallback, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { ArrowDown, ArrowDownToLine, ChevronLeft, ChevronRight } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatAddress } from "../../contract/chat-queue";
import type { DelegationCard, DelegationPage } from "../../contract/delegations";
import type { Agent, ChatTarget, DisplayMessage, Thread } from "../../contract/assistant";
import { language, translate } from "../language";
import { latest } from "./history";
import { MessageHeader, Timestamp } from "./MessageHeader";
import { CopyChatText, MessageText } from "./MessageText";
import { isOwnMessage } from "./thread-origin";
import { WorkLog } from "./WorkLog";
import { DelegationActivity, DelegationHistory } from "./DelegationActivity";
import { DelegationReader } from "./DelegationReader";
import { ThreadActivity } from "./ThreadActivity";
import { SentImages } from "./ChatImages";
import type { useConversation } from "./useConversation";
import { useReply } from "./useReply";
import { useReplyReceipt } from "./useReplyReceipt";

type Props = {
  selected?:Thread; delegations?:DelegationPage;
  api:ChatClient; target:ChatTarget; thread?:string; agent?:Agent; streaming?:{runId:string;started?:number}; messages:DisplayMessage[]; loading:boolean;
  paging:ReturnType<typeof useConversation>["paging"]; children:ReactNode;
};

type LiveProps=Pick<Props,"api"|"agent"> & {address:ChatAddress;live:NonNullable<Props["streaming"]>;onResize?:()=>void};

function LiveReply({api,address,agent,live,onResize}:LiveProps) {
  const {text,error,work}=useReply(api,address,live.runId);
  const content=useRef<HTMLDivElement>(null);
  useLayoutEffect(()=>{
    if (!onResize || !content.current) return;
    const observer=new ResizeObserver(onResize);
    observer.observe(content.current);
    return ()=>observer.disconnect();
  },[onResize]);
  return <div ref={content}>
    {(agent || work) && <WorkLog api={api} address={address} agent={agent} live={{...live,work}}/>}
    {text && <article className="chat-partial" aria-live="off">{text}</article>}
    {error && <p role="alert">{error}</p>}
  </div>;
}

export function MessageLog({api,target,thread,selected,delegations,agent,streaming,messages,paging,loading,children}:Props) {
  const {page,receipt,earlier,later,navigate,matched} = paging;
  const unread=useReplyReceipt(api,target,thread,receipt);
  const live=page.before ? undefined : streaming;
  const address=thread ? {...target,thread} : undefined;
  const log = useRef<HTMLDivElement>(null);
  const [reading,read]=useState<DelegationCard>();
  const [following,follow] = useState(true);
  const scrollDown = useCallback(() => {
    if (log.current) log.current.scrollTop = log.current.scrollHeight;
  },[]);
  useLayoutEffect(()=>{
    if (matched) log.current?.querySelector("[data-match]")?.scrollIntoView({block:"center"});
    else {follow(true);scrollDown();}
  },[page,matched,scrollDown]);
  const last=messages.at(-1);
  useLayoutEffect(()=>{if (following && !matched) scrollDown();},[scrollDown,following,matched,live?.runId,last?.created,last?.compaction?.after,last?.requests?.length,last?.helpers?.length,messages.length]);
  return <>
    {(earlier || page.before) && <nav className="chat-pages" aria-label={translate("発言の履歴")}>
      <button disabled={loading || !earlier} onClick={()=>navigate(earlier)}><ChevronLeft/>{translate("古い発言")}</button>
      <button disabled={loading || !later} onClick={()=>navigate(later)}>{translate("新しい発言")}<ChevronRight/></button>
      {page.before && <button disabled={loading} onClick={()=>navigate(latest)}><ArrowDownToLine/>{translate("最新の発言")}</button>}
    </nav>}
    <div className="chat-scroll">
      <div className="history" ref={log} role="log" aria-busy={loading} onScroll={event=>{
        const view=event.currentTarget;
        follow(view.scrollHeight-view.scrollTop-view.clientHeight<48);
      }}>
        {messages.map((message,index)=>{
          const own=isOwnMessage(message);
          const copy=message.body.trim() && <CopyChatText api={api} text={message.body}/>;
          const answer=message.work?.find(item=>item.status==="answered");
          const heading=address && message.role==="assistant" && message.threadOrigin!=="notice" && (agent || answer?.count || answer?.duration!==undefined);
          const body=<>
            <MessageText api={api} text={message.body}/>
            {thread && message.images && <SentImages key={message.images.group} api={api} target={target} thread={thread} images={message.images}/>}
          </>;
          return <Fragment key={`${message.created}:${index}`}>
            {message.freshSession && <div className="session-divider" role="separator">{translate("新しいセッション")}</div>}
            {address && !!heading && <WorkLog key={answer?.attempt} api={api} address={address} agent={agent} message={message} work={answer}/>}
            <article ref={receipt?.index===index ? unread : undefined} data-unread={receipt?.index===index || undefined}
              aria-label={own ? translate("自分の発言") : undefined} data-role={message.role} data-origin={message.threadOrigin}
              data-match={matched && index===messages.length-1 || undefined}>
              {!own && !heading && <MessageHeader message={message}/>}
              {own ? <div className="sent-bubble">{body}</div> : body}
              <div className={own ? "sent-meta" : "reply-meta"}>
                {own && message.steer && <span className="steer-label">{translate("追加指示")}</span>}
                {message.threadOrigin!=="notice" && <Timestamp value={message.created}/>}{copy}
              </div>
            </article>
            {address && message.role==="user" && message.work?.map(item=>
              <WorkLog key={item.attempt} api={api} address={address} agent={agent} work={item}/>)}
            {address && message.requests && <ThreadActivity api={api} address={address} latest={{items:message.requests}}/>}
            {address && message.helpers && <DelegationActivity api={api} address={address} items={message.helpers} open={read}/>}
            {message.restarted && <div className="session-divider" role="separator" aria-description={new Date(message.restarted).toLocaleString(language())}>
              {translate("再起動後に回答を再開しました")}
            </div>}
            {message.compaction && <details className="chat-recap">
              <summary className="session-divider">{translate("圧縮済み · 推定 {0} → {1} トークン",
                message.compaction.before.toLocaleString(language()),message.compaction.after.toLocaleString(language()))}</summary>
              <div>{message.compaction.summary}</div>
            </details>}
          </Fragment>;
        })}
        {live && address && <LiveReply key={live.runId} api={api} address={address} agent={agent} live={live}
          onResize={following && !matched ? scrollDown : undefined}/>}
        {children}
        {address && delegations && <DelegationHistory api={api} address={address} messages={messages} latest={delegations} open={read}/>}
      </div>
      {!following && <button className="chat-bottom" aria-label={translate("末尾へ移動")} onClick={scrollDown}><ArrowDown/></button>}
    </div>
    {address && reading && <DelegationReader key={reading.id} api={api} address={address} parent={selected} item={reading}
      close={()=>{
        read(undefined);
        const opener=`[data-helper="${CSS.escape(reading.id)}"]`;
        if (!document.activeElement?.matches(opener)) log.current?.querySelector<HTMLElement>(opener)?.focus();
      }}/>}
  </>;
}
