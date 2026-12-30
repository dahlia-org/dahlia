import { useCallback, useContext, useState } from "react";
import { ModelCatalog } from "../model-catalog";
import { CalendarClock, CalendarOff, Plus } from "lucide-react";
import type { AgentModelKind } from "../../contract/agent-model";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { Reminder, Schedule, TaskRequests } from "../../contract/tasks";
import { ConfirmButton } from "../ConfirmButton";
import { language, translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useInbox, useTaskPage } from "./agent-data";
import { requestSetting } from "../setting-route";
import { IntakeSources } from "./intake/IntakeSources";
import { automationLabel, useAgentModels } from "./automation-model";
import { useAgentDirectory } from "./AgentDirectory";
import { AutomationEditor } from "./AutomationEditor";
import { ReviewList } from "./ReviewList";
import { ReminderRow } from "./Reminders";
import { scheduleLabel, sharingScope } from "./schedule-options";

type Props = {api: Client; changes: EventTarget; agent: Agent; settings: (kind:AgentModelKind) => void; visit: (place: AgentPlace) => void};

export function Schedules({api, changes, agent, settings, visit}: Props) {
  const {roster}=useAgentDirectory();
  const sources=useTaskPage(useCallback(()=>api.intakeSources({agent:agent.id}),[api,agent.id]),changes,agent.id);
  const {page, error, retry} = useInbox(api, changes, {agent:agent.id});
  const model = useAgentModels(api,changes,agent.id);
  const catalog=useContext(ModelCatalog)?.catalog;
  const destination = model.failed ? translate("自動実行の設定を読み込めませんでした。") : model.current && automationLabel(model.current,"unattended",catalog);
  const [editor, setEditor] = useState<{schedule?:Schedule;reminder?:Reminder}>();
  const [moved,setMoved] = useState("");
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
      <button className="quiet automation-status" onClick={()=>settings("unattended")} aria-description={translate("Bot のモデル")}>
        {agent.paused ? translate("自動実行は停止中") : translate("自動実行は有効です")}
        {destination && <bdi>{destination}</bdi>}
      </button>
      <button className="primary" onClick={() => setEditor({})}><Plus/>{translate("オートメーションを作成")}</button>
    </div>
    {model.current && !model.current.unattended && <div className="calendar-disabled" role="status">
      <span>{translate("Bot のモデルを選ぶとチャットと自動実行を利用できます。")}</span>
      <button className="quiet" onClick={()=>settings("unattended")}>{translate("モデルを選択")}</button></div>}
    {page?.calendarEnabled===false && page.schedules.some(item=>(item.enabled || item.needsModel) && (item.calendar || item.trigger==="preparation")) &&
      <div className="calendar-disabled"><CalendarOff aria-hidden="true"/><span>{translate("カレンダーがオフのため、予定を使う自動実行は待機しています。")}</span>
        <button className="quiet" onClick={event=>void requestSetting(changes,{page:"calendar"},event.currentTarget)}>{translate("カレンダー設定を開く")}</button></div>}
    {!!page?.schedules.length && <small>{translate("一時停止すると、待機中のタスクも再開まで保留されます。")}</small>}
    {error && <div role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>}
    {moved && <small role="status">{translate("「{0}」にオートメーションを保存しました。",moved)}</small>}
    {failure && <p role="alert">{failure}</p>}
    {!page && !error && <p role="status">{translate("読み込み中…")}</p>}
    {page && <ReviewList api={api} changes={changes} id={agent.id} name={agent.name} scheduled={page.schedules.some(item=>item.trigger === "rollingReview")}/>}
    {page && sources.page?.length===0 && !page.schedules.length && !page.reminders.length && <div className="empty"><CalendarClock/><b>{translate("オートメーションはありません")}</b>
      {translate("時刻やカレンダーの予定、録音の開始・終了に合わせて、Bot に仕事を依頼できます。")}</div>}
    {page?.reminders.map(item=><ReminderRow key={item.id} item={item} disabled={saving} edit={()=>setEditor({reminder:item})} cancel={()=>void change(item.id,"cancelReminder")}/>)}
    {page?.schedules.map(item => <article className="agent-task" key={item.id}>
      <div className="agent-task-meta"><b>{scheduleLabel(item)}</b>
        {!!item.calendar?.conditions?.length && <span>{translate("絞り込みあり")}</span>}
        {sharingScope(item.trigger,item.calendar) && <span aria-description={sharingScope(item.trigger,item.calendar)}>{item.calendar ? translate("予定の名前と日時を共有")
          : item.trigger==="started" || item.trigger==="finished" ? translate("会議名・時刻・ID を送信") : translate("会議内容を共有")}</span>}
        {!item.enabled || agent.paused ? <span>{translate("停止中")}</span> : item.due !== null &&
          <time>{translate("次回 {0}", new Date(item.due).toLocaleString(language(), {dateStyle: "medium", timeStyle: "short"}))}</time>}
        {item.needsModel && <span>{translate("Bot のモデルを選択してから、編集画面で保存し直してください。")}</span>}
      </div>
      <p>{item.prompt}</p>
      <div className="actions">
        <button disabled={saving} onClick={() => setEditor({schedule:item})}>{translate("編集")}</button>
        <button disabled={saving || item.needsModel} onClick={() => change(item.id, item.enabled ? "pause" : "resume")}>{item.enabled ? translate("一時停止") : translate("再開")}</button>
        {item.due !== null && <button disabled={saving || agent.paused || !item.enabled} onClick={() => change(item.id, "run")}>{translate("今すぐ実行")}</button>}
        <ConfirmButton label={translate("オートメーションを削除")} message={translate("このオートメーションを削除し、待機中のタスクを中止しますか？ 実行中のタスクと履歴は残ります。")}
          disabled={saving} accept={() => void change(item.id, "delete")}/>
      </div>
    </article>)}
    {sources.error && <p role="alert">{sources.error}<button onClick={sources.retry}>{translate("再試行")}</button></p>}
    {sources.page && <IntakeSources key={agent.id} api={api} changes={changes} agent={agent} sources={sources.page}
      model={model.failed ? undefined : model.current?.intake}/>}
    {editor && <AutomationEditor api={api} changes={changes} owner={agent.id} roster={roster} calendarEnabled={page?.calendarEnabled}
      {...editor} close={()=>setEditor(undefined)} saved={name=>{setMoved(name);setEditor(undefined);}}/>}
  </section>;
}
