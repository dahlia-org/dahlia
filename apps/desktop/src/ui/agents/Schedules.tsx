import { useCallback, useContext, useState } from "react";
import { ModelCatalog } from "../model-catalog";
import { BellPlus, CalendarClock, CalendarOff, Plus } from "lucide-react";
import type { AgentModelKind } from "../../contract/agent-model";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { Reminder, Schedule, TaskRequests } from "../../contract/tasks";
import { ConfirmButton } from "../ConfirmButton";
import { language, translate } from "../language";
import { requestSetting } from "../setting-route";
import type { AgentPlace } from "../navigation";
import { useInbox, useTaskPage } from "./agent-data";
import { IntakeSources } from "./intake/IntakeSources";
import { automationLabel, useAgentModels } from "./automation-model";
import { TaskEditor } from "./TaskEditor";
import { ReviewList } from "./ReviewList";
import { ReminderEditor, ReminderRow } from "./Reminders";
import { scheduleLabel, sharingScope } from "./schedule-options";
import { routeLabel, useBotThreads } from "./automation-route";
import { destinationLabel } from "../reasoning";

type Props = {api: Client; changes: EventTarget; agent: Agent; settings: (kind:AgentModelKind) => void; visit: (place: AgentPlace) => void};

export function Schedules({api, changes, agent, settings, visit}: Props) {
  const {page, error, retry} = useInbox(api, changes, {agent:agent.id});
  const sources=useTaskPage(useCallback(()=>api.intakeSources({agent:agent.id}),[api,agent.id]),changes,agent.id);
  const model = useAgentModels(api,changes,agent.id);
  const threads = useBotThreads(api,changes,agent.id);
  const catalog=useContext(ModelCatalog)?.catalog;
  const destination = model.failed ? translate("自動実行の設定を読み込めませんでした。") : model.current && automationLabel(model.current,"unattended",catalog);
  const [editor, setEditor] = useState<Schedule | "new">();
  const [reminder,setReminder] = useState<Reminder | "new">();
  const [failure, setFailure] = useState("");
  const [saving, setSaving] = useState(false);
  async function change(id: string, action: TaskRequests["changeSchedule"]["params"]["action"] | "cancelReminder") {
    setSaving(true);
    setFailure("");
    try {
      if (action === "cancelReminder") await api.cancelReminder({agent:agent.id,id});
      else await api.changeSchedule({agent: agent.id, id, action});
      if (action === "run") visit({page: "ai", agent: agent.id, section: "inbox"});
    } catch (reason) { setFailure(String(reason)); }
    finally { setSaving(false); }
  }
  return <section className="details agent-tasks">
    <div className="agent-task-toolbar">
      <button className="quiet automation-status" onClick={()=>settings("unattended")} aria-description={translate("自動実行のモデル")}>
        {agent.paused ? translate("自動実行は停止中") : translate("自動実行は有効です")}
        {destination && <bdi>{destination}</bdi>}
      </button>
      <div className="actions"><button onClick={()=>setReminder("new")}><BellPlus/>{translate("リマインダーを追加")}</button>
        <button className="primary" onClick={() => setEditor("new")}><Plus/>{translate("予定を追加")}</button></div>
    </div>
    {model.current && !model.current.unattended && <div className="calendar-disabled" role="status">
      <span>{translate("自動実行のモデルが未選択です。個別にモデルを指定した予定だけ実行できます。")}</span>
      <button className="quiet" onClick={()=>settings("unattended")}>{translate("モデルを選択")}</button></div>}
    {page?.calendarEnabled===false && page.schedules.some(item=>(item.enabled || item.needsModel) && (item.calendar || item.trigger==="preparation")) &&
      <div className="calendar-disabled"><CalendarOff aria-hidden="true"/><span>{translate("カレンダーがオフのため、予定を使う自動実行は待機しています。")}</span>
        <button className="quiet" onClick={()=>void requestSetting(changes,{page:"calendar"})}>{translate("カレンダー設定を開く")}</button></div>}
    <small>{translate("予定と取り込み元ごとに、指示・実行先・結果の送り先を選べます。")}</small>
    {!!page?.schedules.length && <small>{translate("一時停止すると、待機中のタスクも再開まで保留されます。")}</small>}
    {error && <div role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>}
    {failure && <p role="alert">{failure}</p>}
    {!page && !error && <p role="status">{translate("読み込み中…")}</p>}
    {page && <ReviewList api={api} changes={changes} id={agent.id} name={agent.name} scheduled={page.schedules.some(item=>item.trigger === "rollingReview")}/>}
    {sources.error && <p role="alert">{sources.error}<button onClick={sources.retry}>{translate("再試行")}</button></p>}
    {sources.page && <IntakeSources key={agent.id} api={api} changes={changes} agent={agent} sources={sources.page}
      model={model.failed ? undefined : model.current?.intake} threads={threads} settings={()=>settings("intake")}/>}
    {page && sources.page?.length===0 && !page.schedules.length && !page.reminders.length && <div className="empty"><CalendarClock/><b>{translate("予定はありません")}</b>
      {translate("決まった時刻や録音の開始・終了に合わせて、Bot に仕事を依頼できます。")}</div>}
    {page?.reminders.map(item=><ReminderRow key={item.id} item={item} disabled={saving} edit={()=>setReminder(item)} cancel={()=>void change(item.id,"cancelReminder")}/>)}
    {page?.schedules.map(item => <article className="agent-task" key={item.id}>
      <div className="agent-task-meta"><b>{scheduleLabel(item)}</b>
        {sharingScope(item.trigger) && <span aria-description={sharingScope(item.trigger)}>{item.calendar ? translate("予定の名前と日時を共有") : translate("会議内容を共有")}</span>}
        {!item.enabled || agent.paused ? <span>{translate("停止中")}</span> : item.due !== null &&
          <time>{translate("次回 {0}", new Date(item.due).toLocaleString(language(), {dateStyle: "medium", timeStyle: "short"}))}</time>}
        {item.route && <span>{routeLabel(item.route,threads)}</span>}
        {item.needsModel && <span>{translate("予定を編集してモデルを選択してください。")}</span>}
        {item.destination && <bdi>{destinationLabel(item.destination,catalog)}</bdi>}
      </div>
      <p>{item.prompt}</p>
      <div className="actions">
        <button disabled={saving} onClick={() => setEditor(item)}>{translate("編集")}</button>
        <button disabled={saving || item.needsModel} onClick={() => change(item.id, item.enabled ? "pause" : "resume")}>{item.enabled ? translate("一時停止") : translate("再開")}</button>
        {item.due !== null && <button disabled={saving || agent.paused || !item.enabled} onClick={() => change(item.id, "run")}>{translate("今すぐ実行")}</button>}
        <ConfirmButton label={translate("予定を削除")} message={translate("この予定を削除し、待機中のタスクを中止しますか？ 実行中のタスクと履歴は残ります。")}
          disabled={saving} accept={() => void change(item.id, "delete")}/>
      </div>
    </article>)}
    {editor && <TaskEditor api={api} agent={agent} calendarEnabled={page?.calendarEnabled} automatic={model.failed ? undefined : model.current?.unattended} threads={threads} initial={editor} close={() => setEditor(undefined)} saved={() => setEditor(undefined)}/>}
    {reminder && <ReminderEditor api={api} agent={agent} initial={reminder==="new" ? undefined : reminder} close={()=>setReminder(undefined)}/>}
  </section>;
}
