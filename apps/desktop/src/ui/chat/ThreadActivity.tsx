import { createSignal, Show } from "solid-js";
import { ArrowDownLeft, ArrowUpRight, CircleStop, MessagesSquare } from "@lucide/solid";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import { threadRunActive, type ThreadRun, type ThreadRunPage } from "../../contract/thread-runs";
import { helperLabel } from "../agents/task-label";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { modelLabel } from "../reasoning";
import { RequestGroup, RequestTime } from "./RequestGroup";

type Context={api:Pick<ChatClient,"openRelated"|"stopThreadRun"|"incomingRunPage">;address:ChatAddress;outgoing?:boolean};

function ThreadRow(props:Context & {item:ThreadRun}) {
  const t=createTranslator();
  const [pending,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  const active=()=>threadRunActive(props.item);
  const sharing=()=>!!props.outgoing && !active() && (props.item.delivery==="pending" || props.item.delivery==="relaying");
  const label=()=>t(props.outgoing ? "依頼先の会話を開く" : "依頼元の会話を開く");
  async function act(action:"open"|"stop") {
    if (pending() || action==="stop" && !active() && !sharing()) return;
    lock(true);fail("");
    const {parent,destination,id:run}=props.item;
    const input={...props.address,parent,destination,run};
    try {
      if (action==="open") await props.api.openRelated(input);
      else await props.api.stopThreadRun({...input,notification:sharing()});
    } catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  return <div class="related-row" data-state={sharing() ? "running" : props.item.status}>
    <div class="related-line">
      <button class="quiet related-open" disabled={pending()} onClick={()=>act("open")} aria-description={label()+" · "+modelLabel(props.item.model)}>
        <span class="related-direction">{props.outgoing ? <ArrowUpRight/> : <ArrowDownLeft/>}</span>
        <span class="related-info"><bdi aria-label={label()+": "+props.item.title}>{props.item.title}</bdi><bdi dir="auto">{props.item.prompt}</bdi></span>
        <span class="related-state">
          <span role="status">{sharing() ? t(props.item.delivery==="pending" ? "結果の共有待ち" : "結果を整理中") : helperLabel(props.item.status)}</span>
          <RequestTime item={props.item}/>
        </span>
      </button>
      <Show when={active() || sharing()}><button class="quiet related-stop" disabled={pending()} onClick={()=>act("stop")}
        aria-description={t(sharing() ? "共有を停止" : "依頼を中止")} aria-label={t(sharing() ? "{0} の自動共有を停止" : "{0} の依頼を中止",props.item.title)}>
        <CircleStop/></button></Show>
    </div>
    <Show when={props.outgoing && props.item.status==="completed" && props.item.delivery==="held"}><small>{t("結果は共有されていません。")}</small></Show>
    <Show when={props.item.status==="interrupted"}><small>{t("自動で再送していません。必要なら新たに依頼してください。")}</small></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
  </div>;
}

export function ThreadActivity(props:Context & {latest:ThreadRunPage}) {
  const t=createTranslator();
  return <RequestGroup title={t(props.outgoing ? "依頼した会話" : "受け取った依頼")} icon={<MessagesSquare/>}
    direction={props.outgoing ? "outgoing" : "incoming"} address={props.address} latest={props.latest} active={threadRunActive}
    read={props.outgoing ? undefined : props.api.incomingRunPage} keyFor={item=>item.id}>
    {item=><ThreadRow api={props.api} address={props.address} outgoing={props.outgoing} item={item()}/>}
  </RequestGroup>;
}
