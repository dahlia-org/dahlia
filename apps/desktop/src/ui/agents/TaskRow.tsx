import { useContext, useState } from "react";
import { ArrowUpRight, Check, CircleCheck, Reply } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { taskDestinationChanged, workerActive, type InboxTask, type TaskReply, type TaskRequests } from "../../contract/tasks";
import { requestError, translate } from "../language";
import { date } from "../time";
import { ConfirmButton } from "../ConfirmButton";
import type { AgentPlace } from "../navigation";
import { ModelCatalog } from "../model-catalog";
import { destinationLabel, resolveDestination } from "../reasoning";
import { routeLabel, routeSharing } from "./automation-route";
import { taskLabel } from "./task-label";
import { openResult } from "./open-result";
import { AgentAvatar } from "./AgentAvatar";
import { TaskResolutionPicker } from "./TaskResolutionPicker";
import { QueuedRequests } from "./QueuedRequests";
import { RelatedTasks } from "./RelatedTasks";
import { ReplyEditor } from "./ReplyEditor";
import { useReplyDraft } from "./useReplyDraft";

type Props = {api: Client; visit: (place: AgentPlace) => void; task: InboxTask; agent?: Agent; compact?:boolean};

export function TaskRow({task, agent, api, visit, compact}: Props) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const draft = `task-reply:${task.agent}:${task.id}:${task.revision}`;
  const {prompt,edit,draftError}=useReplyDraft(draft);
  const [expanded, setExpanded] = useState(!!prompt);
  const target = {agent: task.agent, id: task.id};
  const complete = task.status === "completed";
  const active = workerActive(task);
  const unread = !active && !task.seen;
  const question = complete && task.notice === "question";
  const suggestion = complete && task.notice === "suggestion";
  const decision = question || suggestion;
  const catalog=useContext(ModelCatalog)?.catalog;
  const destination = task.executionModel===undefined ? undefined : translate(task.runMode==="automatic" ? "自動実行 · {0}" : "手動依頼 · {0}",destinationLabel(task.executionModel,catalog));
  const retry=task.retryDestination;
  const context=task.retryContext;
  const failure=task.error===`Error: ${taskDestinationChanged}` ? translate(taskDestinationChanged) : task.error;
  const preview = Array.from(task.preview ?? "");
  const blocked = busy || !agent || agent.paused;
  async function run(action: () => Promise<void>) {
    if (busy) return;
    setBusy(true);
    setError("");
    try { await action(); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  function change(action: TaskRequests["changeTask"]["params"]["action"]) {
    void run(() => api.changeTask({...target, revision, action,expected:action==="retry" ? retry : undefined}));
  }
  function open() {
    const {thread} = task;
    if (thread) void run(() => openResult(api,task.agent,thread,task,result=>visit({page:"ai",agent:task.agent,thread:result})));
  }
  function reply(input: TaskReply) {
    void run(async () => {
      await api.replyTask(input);
      edit("");
    });
  }
  const revision = task.revision;
  const dismiss = () => reply({...target, revision, action: "dismiss"});
  return <article className="agent-task" data-unread={unread} data-notice={complete ? task.notice : undefined}>
    <div className="agent-task-meta">
      {!compact && <>
        {unread && <span className="unread-dot" aria-label={translate("未読")}/>}
        <button className="quiet" onClick={() => visit({page: "ai", agent: task.agent})}>
          {agent && <AgentAvatar profile={agent}/>}{agent?.name}
        </button>
        <span className="task-badge" data-status={task.status}>{taskLabel(task)}</span>
      </>}
      {destination && <bdi className="task-model">{destination}</bdi>}
      {active && task.searchGrant && <span>{translate("会議検索あり")}</span>}
      {!compact && <time>{date(task.created)}</time>}
      <TaskResolutionPicker agent={task.agent} worker={task} disabled={busy} change={input=>run(()=>api.resolveTask(input))}/>
    </div>
    {!compact && <p className={preview.length ? "task-context" : undefined}>{task.prompt}</p>}
    {task.calendarNote && <details className="calendar-note">
      <summary>{translate("通知時の予定を表示")}</summary>
      <p dir="auto">{task.calendarNote}</p>
      {task.hasCalendarPage && <button className="quiet" disabled={busy} onClick={()=>run(()=>api.openCalendarPage({agent:task.agent,task:task.id}))}>
        {translate("カレンダーで開く")}<ArrowUpRight/>
      </button>}
    </details>}
    {task.calendarRetryAt && !task.hold && !task.waitingForRecording && <small>{translate("予定を取得できませんでした。会議の開始まで自動で再確認します。")}</small>}
    {!!preview.length && <p>{preview.slice(0, 500).join("")}{preview.length > 500 && "…"}</p>}
    <RelatedTasks items={task.related} open={thread=>visit({page:"ai",agent:task.agent,thread})}/>
    {!!task.queued?.length && <QueuedRequests task={task} items={task.queued} paused={!!agent?.paused} busy={busy}
      cancel={runId=>run(()=>api.cancelQueuedRequest({...target,runId}))}/>}
    {(error || draftError || failure) && <p role="alert">{error || draftError || failure}</p>}
    {!active && task.hold === "revoked" && <small>{translate("予定が変更または削除されたため、このタスクは再試行できません。")}</small>}
    {!active && task.hold === "paused" && <small>{translate("再試行するには予定を再開してください。")}</small>}
    {!active && !complete && !task.hold && task.runMode==="automatic" && <small>{translate("再試行には予定で指定したモデル、未指定の場合は現在の自動実行のモデルを使います。")}</small>}
    {retry && !retry.model && <small>{translate("「設定」→「チャット」で手動タスクのモデルを選択してください。")}</small>}
    {(decision || expanded) && <div className="task-response">
      {!suggestion && <ReplyEditor question={question} prompt={prompt} edit={edit} disabled={blocked} cancel={() => { edit(""); setExpanded(false); }}
        send={prompt => reply({...target, revision, action: question ? "answer" : "followUp", prompt})}/>}
      <small>{agent?.paused ? translate("自動実行は停止中です。Bot の設定から有効にできます。")
        : translate("続けると、このタスクの直近40件と返信を手動タスクのモデルに送ります。外部操作は行いません。")}</small>
    </div>}
    <div className="actions">
      {task.hasIntakeLink && <button disabled={busy} onClick={()=>run(()=>api.openIntakeItem({agent:task.agent,task:task.id}))}>
        {translate("元のメッセージを開く")}<ArrowUpRight/></button>}
      {suggestion && <button className="primary" disabled={blocked} onClick={() => reply({...target, revision, action: "accept"})}>
        <Check/>{translate("採用して続ける")}</button>}
      {decision && (prompt ? <ConfirmButton label={translate("見送る")} message={translate("入力中の回答を破棄して見送りますか？")} disabled={busy} accept={dismiss}/>
        : <button disabled={busy} onClick={dismiss}>{translate("見送る")}</button>)}
      {task.thread && <button disabled={busy} onClick={open}>{translate("結果を開く")}<ArrowUpRight/></button>}
      {active ? <button disabled={busy} onClick={() => change("cancel")}>{translate("中止")}</button>
        : !complete && !task.hold && (retry ? <ConfirmButton key={JSON.stringify(retry)} label={translate("再試行")} disabled={blocked || !retry.model || !resolveDestination(retry,catalog)}
          message={context ? translate("この依頼を再試行しますか？ {0}。{1}",routeLabel(context.route,context.threads),routeSharing(context.route,destinationLabel(retry,catalog)))
            : translate("現在の接続で {0} にこの依頼とタスクの履歴を送りますか？",destinationLabel(retry,catalog))} accept={()=>change("retry")}/>
          : <button disabled={blocked} onClick={() => change("retry")}>{translate("再試行")}</button>)}
      {complete && !decision && !expanded && <button disabled={busy} onClick={() => setExpanded(true)}><Reply/>{translate("追加で依頼")}</button>}
      {!active && !decision && <button className="quiet" disabled={busy} onClick={() => change(unread ? "seen" : "unread")}>
        {unread ? <><CircleCheck/>{translate("既読にする")}</> : translate("未読に戻す")}</button>}
    </div>
  </article>;
}

