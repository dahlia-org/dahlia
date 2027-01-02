import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import type { DelegationCard } from "../../contract/delegations";
import { Delegations, DelegationReader } from "./Delegations";
import { AgentWelcome } from "../agents/AgentWelcome";
import { WorkerLine } from "../agents/WorkerActivity";
import { RequestGroup } from "./RequestGroup";
import { ThreadActivity } from "./ThreadActivity";
import { ArrowUpRight, History, ListChecks } from "@lucide/solid";
import { MessageText } from "./MessageText";
import { RunStatus, WorkLog } from "./WorkLog";
import { ImagePreview } from "./ChatAttachments";
import type { Agent, Conversation, DisplayMessage } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatAddress } from "../../contract/chat-queue";
import { CopyButton } from "../CopyButton";
import { createTranslator } from "../language";
import { language } from "../language-core";
import { earlierPage, laterPage, latest, type HistoryPage } from "./history";
import { isOwnMessage, threadOriginLabel } from "./thread-origin";
import { observeReply } from "./observe-reply";
import { watchReply, type Reply } from "./reply-stream";

type API = Pick<ChatClient,"copyChatText"|"openAgentLink"|"showCanvas"|"chatProgress"|"chatOperations"|"delegationPage"|"delegationDetails"|"delegationResult"|"stopDelegation"|"incomingRunPage"|"openRelated"|"stopThreadRun"|"noticeWorkPage"|"markChatRead"|"chatImage">;
type Props = {
  welcome?:Agent;suggest?:(value:string)=>void;api:API;address:ChatAddress;data:Conversation;busy:boolean;worker:(thread?:string)=>void;page:HistoryPage;current:boolean;navigate:(page?:HistoryPage)=>void;
};

function Message(props:{api:API;address:ChatAddress;message:DisplayMessage;open:(item:DelegationCard)=>void;matched:boolean;unread?:string}) {
  const t = createTranslator();
  const own = ()=>isOwnMessage(props.message);
  const body = createMemo(()=>props.message.body);
  const answer=createMemo(()=>props.message.role==="assistant" && props.message.threadOrigin!=="notice"
    ? props.message.work?.find(work=>work.status==="answered" && (work.count || work.duration!==undefined)) : undefined);
  const time = ()=>new Date(props.message.created);
  return <>
    <Show when={props.message.freshSession}><div class="session-divider" role="separator">{t("新しいセッション")}</div></Show>
    <Show when={answer()?.attempt} keyed>{attempt=>
      <WorkLog api={props.api} address={props.address} attempt={attempt} work={answer()} count={answer()?.count ?? 0} answer={props.message}/>}
    </Show>
    <article data-role={props.message.role} data-origin={props.message.threadOrigin}
      data-match={props.matched || undefined} data-unread={props.unread ? true : undefined}
      aria-label={own() ? t("自分の発言") : undefined}>
      <Show when={props.message.threadOrigin} keyed>{origin=><header><b>{threadOriginLabel(origin)}</b></header>}</Show>
      <Show when={props.message.agentTurn}>{turn=><span class="steer-label">{t(turn()==="notice" ? "イベント通知" : "最初のメッセージ")}</span>}</Show>
      <div class={own() ? "sent-bubble" : undefined}>
        <MessageText api={props.api} text={body()}/>
        <Show when={props.message.images?.group} keyed>{group=>{
          const [open,show]=createSignal(false);
          const count=()=>props.message.images!.count;
          return <>
            <button class="sent-images quiet" type="button" aria-haspopup="dialog" onClick={()=>show(true)}>{t("添付画像 · {0} 枚",count())}</button>
            <Show when={open()}><ImagePreview start={0} count={count()} close={()=>show(false)}
              load={index=>props.api.chatImage({...props.address,group,index})}/></Show>
          </>;
        }}</Show>
      </div>
      <div class={own() ? "sent-meta" : "reply-meta"}>
        <Show when={props.message.steer}><span class="steer-label">{t("追加指示")}</span></Show>
        <Show when={props.message.threadOrigin!=="notice"}>
          <time datetime={time().toISOString()}>{time().toLocaleString(language(),{month:"short",day:"numeric",hour:"2-digit",minute:"2-digit"})}</time>
        </Show>
        <Show when={body().trim()}><CopyButton label={t("発言をコピー")} write={()=>props.api.copyChatText({text:body()})}/></Show>
      </div>
    </article>
    <For each={props.message.role==="user" ? props.message.work : undefined} keyed={work=>work.attempt}>{work=>
      <WorkLog api={props.api} address={props.address} attempt={work().attempt} work={work()} count={work().count}/>}
    </For>
    <Show when={props.message.requests?.length}><ThreadActivity api={props.api} address={props.address}
      latest={{items:props.message.requests!}} outgoing/></Show>
    <Show when={props.message.helpers?.length}><Delegations api={props.api} address={props.address}
      latest={{items:props.message.helpers!}} open={props.open}/></Show>
    <Show when={props.message.restarted}>{time=><div class="session-divider" role="separator" aria-description={new Date(time()).toLocaleString(language())}>
      {t("再起動後に回答を再開しました")}
    </div>}</Show>
    <Show when={props.message.compaction} keyed>{recap=><details class="chat-recap">
      <summary class="session-divider">{t("圧縮済み · 推定 {0} → {1} トークン",recap.before.toLocaleString(language()),recap.after.toLocaleString(language()))}</summary>
      <div>{recap.summary}</div>
    </details>}</Show>
  </>;
}

function Streaming(props:{api:API;address:ChatAddress;runId:string;follow:()=>void}) {
  const [reply,publish]=createSignal<Reply>({text:"",error:""});
  createEffect(()=>props.runId,id=>watchReply(props.api,props.address,id,publish));
  const work=createMemo(()=>reply().work);
  let content!:HTMLDivElement;
  createEffect(()=>true,()=>{
    const observer=new ResizeObserver(()=>props.follow());
    observer.observe(content);
    return ()=>observer.disconnect();
  });
  return <div ref={content}>
    <Show when={work()}>{current=><WorkLog api={props.api} address={props.address} attempt={props.runId}
      count={current().count} revision={current().revision}/>}</Show>
    <Show when={reply().text}><article class="chat-partial" aria-live="off">{reply().text}</article></Show>
    <Show when={reply().error}><p role="alert">{reply().error}</p></Show>
  </div>;
}

export function MessageLog(props:Props) {
  const t=createTranslator();
  const [reading,read]=createSignal<DelegationCard>();
  const history=createMemo(()=>{
    const page=props.data.delegations;
    if (!page || !page.next && page.items.every(item=>props.data.messages.some(message=>message.helpers?.some(row=>row.id===item.id)))) return;
    return page;
  });
  const [following,follow]=createSignal(true);
  let log!:HTMLDivElement;
  const earlier=()=>earlierPage(props.page,props.data);
  const later=()=>laterPage(props.page,props.data.nextBefore);
  const matched=()=>!!props.page.match && props.data.last===props.page.match;
  const live=()=>!props.page.before && props.data.running && !props.data.compacting &&
    props.data.activeThread===props.address.thread && props.data.runId;
  const receipt=createMemo(()=>{
    const reply=props.data.visibleReply;
    if (props.current && !props.page.match && reply &&
      props.data.threads.find(row=>row.id===props.address.thread)?.unreadReply===reply.attempt) return reply;
  });
  createEffect(receipt,reply=>{
    if (!reply) return;
    const article=log.querySelector<HTMLElement>("article[data-unread]");
    if (article) return observeReply(props.api,props.address,props.address.thread,reply.attempt,article,()=>untrack(receipt)===reply);
  });
  function down() {log.scrollTop=log.scrollHeight;}
  function scroll() {if (untrack(()=>following() && !matched())) down();}
  createEffect(()=>props.page,()=>{
    if (untrack(matched)) log.querySelector("[data-match]")?.scrollIntoView({block:"center"});
    else {follow(true);down();}
  });
  createEffect(()=>props.data.messages,scroll);
  return <>
    <Show when={earlier() || props.page.before}><nav class="chat-pages" aria-label={t("発言の履歴")}>
      <button disabled={!props.current || !earlier()} onClick={()=>props.navigate(earlier())}>{t("古い発言")}</button>
      <button disabled={!props.current || !later()} onClick={()=>props.navigate(later())}>{t("新しい発言")}</button>
      <Show when={props.page.before}><button disabled={!props.current} onClick={()=>props.navigate(latest)}>{t("最新の発言")}</button></Show>
    </nav></Show>
    <div class="chat-scroll">
      <div class="history" ref={log} role="log" aria-busy={props.current ? "false" : "true"}
        onScroll={()=>follow(log.scrollHeight-log.scrollTop-log.clientHeight<48)}>
        <For each={props.data.messages} keyed={false}>{(message,index)=>
          <Message api={props.api} open={read} address={props.address} message={message()} matched={matched() && index===props.data.messages.length-1}
            unread={receipt()?.index===index ? receipt()?.attempt : undefined}/>
        }</For>
        <Show when={live()} keyed>{id=><Streaming api={props.api} address={props.address} runId={id} follow={scroll}/>}</Show>
        <Show when={props.welcome}>{agent=><AgentWelcome agent={agent()} suggest={props.suggest}/>}</Show>
        <Show when={props.address.scope==="agent" && props.data.workers?.length}>
          <section class="worker-activity" aria-label={t("この会話からの依頼")}>
            <div><ListChecks/>{t("この会話からの依頼")}
              <button class="quiet" disabled={props.busy} onClick={()=>props.worker()}>{t("受信箱")}<ArrowUpRight/></button>
            </div>
            <For each={props.data.workers}>{item=><button class="quiet" disabled={props.busy} onClick={()=>props.worker(item.thread ?? undefined)}>
              <WorkerLine item={item}/><ArrowUpRight/>
            </button>}</For>
          </section>
        </Show>
        <Show when={props.address.thread && props.data.incomingRuns?.items.length}>
          <ThreadActivity api={props.api} address={props.address} latest={props.data.incomingRuns!}/>
        </Show>
        <Show when={!!props.address.thread && props.address.scope==="agent" && props.data.noticeWork}>{page=>
          <RequestGroup title={t("回答のない Bot の操作履歴")} icon={<History/>} direction="history" address={props.address}
            latest={page()} active={()=>false} read={props.api.noticeWorkPage} keyFor={item=>item.attempt}>
            {item=><WorkLog api={props.api} address={props.address} attempt={item().attempt} work={item()} count={item().count} noticeStarted={item().started}/>}
          </RequestGroup>}
        </Show>
        <Show when={history()}>{page=><Delegations api={props.api} address={props.address} latest={page()} history open={read}/>}</Show>
      </div>
      <Show when={!following()}><button class="chat-bottom" onClick={()=>{follow(true);down();}}>{t("末尾へ移動")}</button></Show>
    </div>
    <Show when={reading()} keyed>{item=><DelegationReader api={props.api} address={props.address} item={item}
      parent={props.data.threads.find(row=>row.id===props.address.thread)} close={()=>read(undefined)}/>}</Show>
    <Show when={props.data.running && props.data.runId}><RunStatus agentTurn={props.data.agentTurn}
      started={props.data.started} waiting={props.data.waitingForModel} reviewing={props.data.reviewing} compacting={props.data.compacting}/></Show>
  </>;
}
