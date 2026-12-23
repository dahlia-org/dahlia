import { useId, useRef } from "react";
import { CheckCircle2, ChevronRight, CircleAlert, CircleStop, FileText, Image, LoaderCircle, X } from "lucide-react";
import type { Client } from "../../contract/api";
import type { SummaryBatch, SummaryTask } from "../../contract/assistant";
import type { ActivitySnapshot } from "../../contract/workspace";
import { requestError, translate } from "../language";
import { positionSummaryPopover } from "./popover";
import "./summary-activity.css";

type Actions = {
  api: Pick<Client, "interrupt" | "dismissSummaryTask" | "stopBatch" | "dismissBatch">;
  act: (request: Promise<void>, meeting?: string) => void;
  open: (id: string) => void;
};
type Props = Actions & {state: Pick<ActivitySnapshot, "summaries" | "batch" | "titles">};
const stages = {
  preparing: "要約を準備中", images: "画像を解析中", writing: "要約を作成中",
  stopping: "中止中", stopped: "要約を中止しました", failed: "要約を作成できませんでした",
} as const;
const statuses = {running:"実行中", stopping:"中止中", stopped:"中止済み", finished:"終了"} as const;

function MeetingLink({title, status, open}: {title?: string; status: string; open: () => void}) {
  const name = title || translate("新しいミーティング");
  return <button className="summary-activity-link" aria-description={translate("要約を開く：{0}", name)} onClick={open}>
    <span><bdi>{name}</bdi><small>{status}</small></span><ChevronRight aria-hidden/>
  </button>;
}

function finished(task: SummaryTask) {
  return task.stage === "failed" || task.stage === "stopped";
}

function TaskRow({api, act, open, task, title}: Actions & {task: SummaryTask; title?: string}) {
  const {id, runId, stage} = task;
  const settled = finished(task);
  const Icon = stage === "failed" ? CircleAlert : stage === "stopped" ? CircleStop : stage === "images" ? Image : FileText;
  const label = translate(settled ? "閉じる" : "要約を中止");
  return <div className="summary-task" data-stage={stage}>
    <Icon aria-hidden/>
    <MeetingLink title={title} status={translate(stages[stage])} open={()=>open(id)}/>
    <button className="summary-task-action" aria-label={label} disabled={stage === "stopping"}
      onClick={()=>act(settled ? api.dismissSummaryTask({id, runId}) : api.interrupt({id, runId}), id)}>
      {settled ? <X aria-hidden/> : <CircleStop aria-hidden/>}
    </button>
  </div>;
}

function BatchProgress({api, act, open, batch, current, titles}: Actions & {
  batch: SummaryBatch; current?: SummaryTask; titles: ActivitySnapshot["titles"];
}) {
  const {status, runId, saved, total, failures} = batch;
  const running = status === "running" || status === "stopping";
  const label = translate("一括要約 · {0} · {1}/{2} 件保存", translate(statuses[status]), saved, total);
  return <div className="summary-batch">
    <div role="status">{label}</div>
    <progress value={saved + failures.length} max={total} aria-label={translate("一括要約")}/>
    {current && <MeetingLink title={titles[current.id]} status={translate(stages[current.stage])} open={()=>open(current.id)}/>}
    {!!failures.length && <details>
      <summary>{translate("失敗 {0} 件", failures.length)}</summary>
      {failures.map(({id, message}) => <MeetingLink key={id} title={titles[id]} status={requestError(message)} open={()=>open(id)}/>)}
    </details>}
    <button className="summary-batch-action" disabled={status === "stopping"}
      onClick={()=>act(running ? api.stopBatch({runId}) : api.dismissBatch({runId}))}>
      {running ? <CircleStop aria-hidden/> : <X aria-hidden/>}{translate(running ? "一括要約を中止" : "閉じる")}
    </button>
  </div>;
}

export function SummaryActivity({state, api, act, open}: Props) {
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const {batch, summaries, titles} = state;
  const tasks = summaries.filter(task=>!task.batch);
  const count = tasks.length + Number(!!batch);
  if (!count) return null;
  const current = summaries.find(task=>task.batch);
  const running = batch?.status === "running" || batch?.status === "stopping" || tasks.some(task=>!finished(task));
  const failed = !!batch?.failures.length || tasks.some(task=>task.stage === "failed");
  const Icon = running ? LoaderCircle : failed ? CircleAlert : batch?.status === "finished" ? CheckCircle2 : CircleStop;
  const label = count > 1 ? translate("要約の進捗：{0}件", count) : batch ? translate("一括要約") : translate(stages[tasks[0].stage]);
  const actions = {api, act, open: (meeting: string) => {
    panel.current?.hidePopover();
    open(meeting);
  }};
  return <>
    <button className="summary-activity-trigger electrobun-webkit-app-region-no-drag" ref={trigger} popoverTarget={id}
      aria-label={label} data-running={running} data-failed={failed}>
      <Icon aria-hidden/><span>{count > 1 ? translate("要約") : label}</span>
      {count > 1 ? count : batch && `${batch.saved + batch.failures.length}/${batch.total}`}
    </button>
    <div ref={panel} id={id} popover="auto" role="group" aria-label={translate("要約の進捗")}
      className="summary-activity electrobun-webkit-app-region-no-drag" onToggle={event=>{
        if (event.newState !== "open" || !trigger.current) return;
        positionSummaryPopover(event.currentTarget, trigger.current);
        event.currentTarget.querySelector<HTMLButtonElement>("button:enabled")?.focus({preventScroll:true});
      }}>
      <strong>{translate("要約の進捗")}</strong>
      {batch && <BatchProgress {...actions} batch={batch} current={current} titles={titles}/>}
      {tasks.map(task=><TaskRow {...actions} key={task.runId} task={task} title={titles[task.id]}/>)}
    </div>
  </>;
}
