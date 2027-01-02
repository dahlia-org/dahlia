import { createMemo, createSignal, For, Show } from "solid-js";
import { CheckCircle2, ChevronRight, CircleAlert, CircleStop, FileText, Image, LoaderCircle, X } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { SummaryTask } from "../../contract/assistant";
import type { ActivitySnapshot } from "../../contract/workspace";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { positionSummaryPopover } from "./popover";
import "./summary-activity.css";

type Props={
  api:Pick<Client,"interrupt"|"dismissSummaryTask"|"stopBatch"|"dismissBatch">;
  state:ActivitySnapshot;open:(id:string)=>void;
};
const stages={
  preparing:"要約を準備中",images:"画像を解析中",writing:"要約を作成中",
  stopping:"中止中",stopped:"要約を中止しました",failed:"要約を作成できませんでした",
} as const;
const statuses={running:"実行中",stopping:"中止中",stopped:"中止済み",finished:"終了"} as const;
const finished=(task:SummaryTask)=>task.stage==="failed" || task.stage==="stopped";

export function SummaryActivity(props:Props) {
  const t=createTranslator();
  const id=crypto.randomUUID();
  let trigger!:HTMLButtonElement,panel!:HTMLDivElement;
  const batch=()=>props.state.batch;
  const active=()=>batch()?.status==="running" || batch()?.status==="stopping";
  const tasks=createMemo(()=>props.state.summaries.filter(task=>!task.batch));
  const current=()=>props.state.summaries.find(task=>task.batch);
  const count=()=>tasks().length+Number(!!batch());
  const running=()=>active() || tasks().some(task=>!finished(task));
  const failed=()=>!!batch()?.failures.length || tasks().some(task=>task.stage==="failed");
  const label=()=>count()>1 ? t("要約の進捗：{0}件",count()) : batch() ? t("一括要約") : t(stages[tasks()[0].stage]);
  const [error,fail]=createSignal("");
  async function act(request:Promise<void>) {
    fail("");
    try {await request;} catch (reason) {fail(requestError(reason));}
  }
  function MeetingLink(link:{id:string;status:string}) {
    const name=()=>props.state.titles[link.id] || t("新しいミーティング");
    return <button class="summary-activity-link" aria-description={t("要約を開く：{0}",name())}
      onClick={()=>{panel.hidePopover();props.open(link.id);}}>
      <span><bdi>{name()}</bdi><small>{link.status}</small></span><ChevronRight aria-hidden="true"/>
    </button>;
  }
  return <Show when={count()>0}>
    <button class="summary-activity-trigger electrobun-webkit-app-region-no-drag" ref={trigger} popovertarget={id}
      aria-label={label()} data-running={running()} data-failed={failed()}>
      {running() ? <LoaderCircle/> : failed() ? <CircleAlert/> : batch()?.status==="finished" ? <CheckCircle2/> : <CircleStop/>}
      <span>{count()>1 ? t("要約") : label()}</span>
      {count()>1 ? count() : <Show when={batch()}>{row=><>{row().saved+row().failures.length}/{row().total}</>}</Show>}
    </button>
    <div ref={panel} id={id} popover="auto" role="group" aria-label={t("要約の進捗")}
      class="summary-activity electrobun-webkit-app-region-no-drag" onToggle={event=>{
        if (event.newState!=="open") return;
        positionSummaryPopover(panel,trigger);
        panel.querySelector<HTMLButtonElement>("button:enabled")?.focus({preventScroll:true});
      }}>
      <strong>{t("要約の進捗")}</strong>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <Show when={batch()}>{row=><div class="summary-batch">
        <div role="status">{t("一括要約 · {0} · {1}/{2} 件保存",t(statuses[row().status]),row().saved,row().total)}</div>
        <progress max={row().total} value={row().saved+row().failures.length} aria-label={t("一括要約")}/>
        <Show when={current()}>{task=><MeetingLink id={task().id} status={t(stages[task().stage])}/>}</Show>
        <Show when={row().failures.length>0}><details>
          <summary>{t("失敗 {0} 件",row().failures.length)}</summary>
          <For each={row().failures} keyed={item=>item.id}>{item=><MeetingLink id={item().id} status={requestError(item().message)}/>}</For>
        </details></Show>
        <button class="summary-batch-action" disabled={row().status==="stopping"} onClick={()=>{
          const runId=row().runId;
          void act(active() ? props.api.stopBatch({runId}) : props.api.dismissBatch({runId}));
        }}>{active() ? <CircleStop/> : <X/>}{t(active() ? "一括要約を中止" : "閉じる")}</button>
      </div>}</Show>
      <For each={tasks()} keyed={task=>task.runId}>{task=>
        <div class="summary-task" data-stage={task().stage}>
          {task().stage==="failed" ? <CircleAlert/> : task().stage==="stopped" ? <CircleStop/> : task().stage==="images" ? <Image/> : <FileText/>}
          <MeetingLink id={task().id} status={t(stages[task().stage])}/>
          <button class="summary-task-action" aria-label={t(finished(task()) ? "閉じる" : "要約を中止")} disabled={task().stage==="stopping"}
            onClick={()=>{
              const {id,runId}=task();
              void act(finished(task()) ? props.api.dismissSummaryTask({id,runId}) : props.api.interrupt({id,runId}));
            }}>{finished(task()) ? <X/> : <CircleStop/>}</button>
        </div>}
      </For>
    </div>
  </Show>;
}
