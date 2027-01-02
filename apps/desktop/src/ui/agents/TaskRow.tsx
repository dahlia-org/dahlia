import { ArrowUpRight, Check, CircleCheck, ListOrdered, ListTree, Reply } from "@lucide/solid";
import { createMemo, createSignal, For, Show, untrack } from "solid-js";
import type { Client } from "../../contract/api";
import type { Model } from "../../contract/provider";
import { taskDestinationChanged, workerActive, type InboxTask, type TaskReply, type TaskRequests } from "../../contract/tasks";
import { Confirm } from "../ConfirmButton";
import { createLanguage, createTranslator } from "../language";
import type { AgentPlace } from "../navigation";
import { destinationLabel, resolveDestination } from "../reasoning";
import { date } from "../time";
import { TaskResolution } from "../WorkerStatus";
import { AgentAvatar } from "./AgentAvatar";
import { createReply, Dismiss, ReplyEditor } from "./InboxReply";
import { openResult } from "./open-result";
import { taskLabel } from "./task-label";
import "./related-tasks.css";
import "./queued-requests.css";

type Props={
  api:Pick<Client,"changeTask"|"replyTask"|"resolveTask"|"openIntakeItem"|"openCalendarPage"|"cancelQueuedRequest">;
  task:InboxTask;agent?:Awaited<ReturnType<Client["agentRoster"]>>[number];catalog?:Model[];
  visit:(place:AgentPlace)=>void;openAgent:(id:string)=>void;
};

export function TaskRow(props:Props) {
  const t=createTranslator(),language=createLanguage();
  const {api}=props;
  const task=()=>props.task;
  const {id,agent,revision}=untrack(task);
  const target={id,agent,revision};
  const {prompt,edit,error,busy,run}=createReply(`task-reply:${agent}:${id}:${revision}`);
  const [expanded,expand]=createSignal(!!untrack(prompt));
  const complete=()=>task().status==="completed";
  const active=()=>workerActive(task());
  const unread=()=>!active() && !task().seen;
  const question=()=>complete() && task().notice==="question";
  const suggestion=()=>complete() && task().notice==="suggestion";
  const decision=()=>question() || suggestion();
  const blocked=()=>busy() || !props.agent || props.agent.paused;
  const failure=()=>task().error==="Error: "+taskDestinationChanged ? t(taskDestinationChanged) : task().error;
  const preview=createMemo(()=>{
    const chars=Array.from(task().preview ?? "");
    return chars.slice(0,500).join("")+(chars.length>500 ? "…" : "");
  });
  const retry=()=>task().retryDestination;
  const retryLabel=()=>destinationLabel(retry()!,props.catalog);
  const change=(action:TaskRequests["changeTask"]["params"]["action"])=>run(()=>
    api.changeTask({...target,action,expected:action==="retry" ? retry():undefined}));
  const reply=(input:TaskReply)=>run(async()=>{await api.replyTask(input);edit("");});
  function open() {
    const row=task();
    if (row.thread) void run(()=>openResult(api,agent,row.thread!,row,thread=>{
      props.visit({page:"ai",agent,thread,position:row.resultPosition});
    }));
  }
  return <article class="agent-task" data-unread={String(unread())} data-notice={complete() ? task().notice:undefined}>
    <div class="agent-task-meta">
      {unread() && <span class="unread-dot" aria-label={t("未読")}/>}
      <Show when={props.agent}>{owner=><button class="quiet" onClick={()=>props.openAgent(agent)}>
        <AgentAvatar agent={owner()}/><bdi>{owner().name}</bdi></button>}</Show>
      <span class="task-badge" data-status={task().status}>{(language(),taskLabel(task()))}</span>
      {task().executionModel!==undefined && <bdi class="task-model">{t(task().runMode==="automatic" ? "自動実行 · {0}":"手動依頼 · {0}",
        destinationLabel(task().executionModel ?? null,props.catalog))}</bdi>}
      {active() && task().searchGrant && <span>{t("会議検索あり")}</span>}
      <time>{(language(),date(task().created))}</time>
      <TaskResolution worker={task()} disabled={busy()} change={resolution=>{
        const {status,placement,resolution:expected}=task();
        void run(()=>api.resolveTask({...target,status,placement,expected,resolution}));
      }}/>
    </div>
    <p class={preview() ? "task-context":undefined}>{task().prompt}</p>
    {task().calendarNote && <details class="calendar-note">
      <summary>{t("通知時の予定を表示")}</summary>
      <p dir="auto">{task().calendarNote}</p>
      {task().hasCalendarPage && <button class="quiet" disabled={busy()} onClick={()=>run(()=>api.openCalendarPage({agent,task:id}))}>
        {t("カレンダーで開く")}<ArrowUpRight/>
      </button>}
    </details>}
    {!!task().calendarRetryAt && !task().hold && !task().waitingForRecording && <small>{t("予定を取得できませんでした。自動で再確認します。")}</small>}
    {preview() && <p>{preview()}</p>}
    {!!task().related?.length && <div class="signal-tasks" role="group" aria-label={t("関連タスクの候補")}>
      <small><ListTree/>{t("関連タスクの候補")}</small>
      <For each={task().related ?? []} keyed={item=>item.id}>{item=>
        <button class="quiet" onClick={()=>props.visit({page:"ai",agent,thread:item().thread})}><bdi>{item().title}</bdi><ArrowUpRight/></button>}
      </For>
    </div>}
    {!!task().queued?.length && <section class="queued-requests" aria-label={t("送信待ちの追加依頼")}>
      <div><ListOrdered/><strong>{t("送信待ち · {0} 件",task().queued!.length)}</strong>
        <span>{t(props.agent?.paused || task().hold==="paused" ? "再開するまで送信しません。" :
          task().status==="failed" || task().status==="cancelled" ? "前の依頼が完了していないため、送信を保留しています。" :
          decision() ? "質問への回答や提案の確認が終わるまで待機します。" : "今の作業が終わり次第、上から順に送ります。")}</span>
      </div>
      <ol><For each={task().queued ?? []} keyed={item=>item.runId}>{item=><li>
        <div><p dir="auto">{item().preview}</p><small><bdi>{(language(),destinationLabel(item(),props.catalog))}</bdi> · <time>{(language(),date(item().created))}</time></small></div>
        <Confirm disabled={busy()} label={t("送信を取り消す")} run={()=>void run(()=>api.cancelQueuedRequest({agent,id,runId:item().runId}))}
          message={t("「{0}」を送信待ちから外します。ほかの依頼はそのままです。",item().preview)}/>
      </li>}</For></ol>
    </section>}
    {(error() || failure()) && <p role="alert">{error() || failure()}</p>}
    {!active() && task().hold==="revoked" && <small>{t("オートメーションが変更または削除されたため、このタスクは再試行できません。")}</small>}
    {!active() && task().hold==="paused" && <small>{t("再試行するにはオートメーションを再開してください。")}</small>}
    {!active() && !complete() && !task().hold && task().runMode==="automatic" && <small>{t("再試行の前に、送信先のモデルを確認してください。")}</small>}
    {retry() && !retry()?.model && <small>{t(task().runMode==="automatic" ? "Bot の設定でモデルを選択してください。" : "「設定」→「チャット」で手動タスクのモデルを選択してください。")}</small>}
    {(decision() || expanded()) && <div class="task-response">
      {!suggestion() && <ReplyEditor question={question()} prompt={prompt()} edit={edit} disabled={blocked()} cancel={()=>{edit("");expand(false);}}
        send={value=>void reply({...target,action:question() ? "answer":"followUp",prompt:value})}/>}
      <small>{props.agent?.paused ? t("自動実行は停止中です。Bot の設定から有効にできます。")
        : t("続けると、このタスクの直近40件と返信を手動タスクのモデルに送ります。外部操作は行いません。")}</small>
    </div>}
    <div class="actions">
      {task().hasIntakeLink && <button disabled={busy()} onClick={()=>run(()=>api.openIntakeItem({agent,task:id}))}>{t("元のメッセージを開く")}<ArrowUpRight/></button>}
      {suggestion() && <button class="primary" disabled={blocked()} onClick={()=>reply({...target,action:"accept"})}><Check/>{t("採用して続ける")}</button>}
      {decision() && <Dismiss prompt={prompt()} disabled={busy()} run={()=>void reply({...target,action:"dismiss"})}/>}
      {task().thread && <button disabled={busy()} onClick={open}>{t("結果を開く")}<ArrowUpRight/></button>}
      {active() ? <button disabled={busy()} onClick={()=>change("cancel")}>{t("中止")}</button> :
        !complete() && !task().hold && <Show when={retry() && JSON.stringify(retry())} keyed fallback={<button disabled={blocked()} onClick={()=>change("retry")}>{t("再試行")}</button>}>
          {_destination=><Confirm label={t("再試行")} disabled={blocked() || !retry()?.model || !resolveDestination(retry()!,props.catalog)}
            message={task().runMode==="automatic" ? t("{0} を使って再試行しますか？",retryLabel())
              : t("現在の接続で {0} にこの依頼とタスクの履歴を送りますか？",retryLabel())} run={()=>void change("retry")}/>}
        </Show>}
      {complete() && !decision() && !expanded() && <button disabled={busy()} onClick={()=>expand(true)}><Reply/>{t("追加で依頼")}</button>}
      {!active() && !decision() && <button class="quiet" disabled={busy()} onClick={()=>change(unread() ? "seen":"unread")}>
        {unread() ? <><CircleCheck/>{t("既読にする")}</> : t("未読に戻す")}</button>}
    </div>
  </article>;
}
