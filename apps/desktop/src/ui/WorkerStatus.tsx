import { createEffect, createSignal, Show } from "solid-js";
import { CheckCheck, ChevronDown, CircleCheck, CircleDashed, CircleMinus, Clock3, CornerUpLeft, MessagesSquare } from "@lucide/solid";
import type { ChatClient } from "../contract/chat-window";
import { workerActive, workerSettled, type WorkerThread } from "../contract/tasks";
import { observeReport } from "./agents/open-result";
import { requestError } from "./language-core";
import { createTranslator } from "./language";

type Props={api:Pick<ChatClient,"changeTask"|"moveWorker"|"resolveTask">;agent:string;worker:WorkerThread;disabled:boolean;latest:boolean};

export function WorkerStatus(props:Props) {
  const t=createTranslator();
  const [busy,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  const active=()=>workerActive(props.worker);
  const settled=()=>workerSettled(props.worker);
  const settling=()=>active() && props.worker.placement==="settling";
  const disabled=()=>props.disabled || busy();
  createEffect(()=>props.latest && props.worker,worker=>{
    if (worker) return observeReport(props.api,props.agent,worker,fail);
  });
  async function change(value?:WorkerThread["resolution"]) {
    if (disabled()) return;
    const {id,revision,placement,status,resolution:expected}=props.worker;
    const target={agent:props.agent,id,revision,placement};
    lock(true);fail("");
    try {
      if (value===undefined) await props.api.moveWorker({...target,settled:!settled() && !settling()});
      else await props.api.resolveTask({...target,status,expected,resolution:value});
    } catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  return <div class="worker-status" data-settled={String(settled())}>
    {settled() ? <><CheckCheck/>{t("対応済み")}</> : active() ? <><Clock3/>{t(settling() ? "終了後に対応済みへ移動" :
      props.worker.status==="pending" ? "待機中" : "実行中")}</> : <><MessagesSquare/>{t("タスクの会話")}</>}
    <TaskResolution worker={props.worker} disabled={disabled()} change={change}/>
    <button class="quiet" onClick={()=>change()} disabled={disabled()}>
      {settled() || settling() ? <><CornerUpLeft/>{t(settling() ? "移動を取り消す" : "チャットに戻す")}</> :
        <><CircleCheck/>{t("対応済みにする")}</>}
    </button>
    <Show when={error()}><span role="alert">{error()}</span></Show>
  </div>;
}

export function TaskResolution(props:{worker:WorkerThread;disabled:boolean;change:(value:WorkerThread["resolution"])=>void}) {
  const t=createTranslator();
  const resolution=()=>props.worker.resolution;
  const label=()=>t(resolution()==="done" ? "完了" : resolution()==="dismissed" ? "見送り済み" : "タスクを整理");
  return <label class="task-resolution" data-resolution={resolution() ?? "open"} data-disabled={String(props.disabled)}
      aria-description={workerActive(props.worker) ? t("実行は中止せず、終了後に会話を対応済みに移します。未読や質問・提案はそのままです。") : label()}>
      {resolution()==="done" ? <CircleCheck/> : resolution()==="dismissed" ? <CircleMinus/> : <CircleDashed/>}{label()}<ChevronDown/>
      <select aria-label={label()} disabled={props.disabled} onChange={event=>{
        const value=event.currentTarget.value;
        event.currentTarget.selectedIndex=0;
        if (value==="done" || value==="dismissed" || value==="") props.change(value || null);
      }}>
        <option selected disabled value={resolution() ?? ""}>{label()}</option>
        <Show when={resolution()} fallback={<>
          <option value="done">{t("タスクを完了にする")}</option>
          <option value="dismissed">{t("タスクを見送りにする")}</option>
        </>}><option value="">{t("タスクを再開")}</option></Show>
      </select>
    </label>;
}
