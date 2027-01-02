import { createSignal } from "solid-js";
import { createWorkspaceQuery } from "../workspace-query";
import { createAgentProfileQuery, watchAgentQuery } from "./agent-queries";
import { destinationLabel } from "../reasoning";
import { date } from "../time";
import { Bell, CalendarClock, CalendarOff, Plus } from "@lucide/solid";
import type { AgentModelKind } from "../../contract/agent-model";
import type { AutomationAPI, DestinationLabel } from "./automation-api";
import type { AgentIdentity } from "../../contract/assistant";
import type { Reminder, Schedule, TaskRequests } from "../../contract/tasks";
import { Confirm } from "../ConfirmButton";
import { language, translate } from "../language-core";
import type { AgentPlace } from "../navigation";
import { requestSetting } from "../setting-request";
import { IntakeSources } from "./intake/IntakeSources";
import { AutomationEditor } from "./AutomationEditor";
import { ReviewList } from "./ReviewList";
import { scheduleLabel, sharingScope } from "./schedule-options";

type Props = {api: AutomationAPI; changes: EventTarget; roster:(AgentIdentity & {paused:boolean})[];id:string; settings: (kind:AgentModelKind) => void; visit: (place: AgentPlace) => void};

export function Schedules(props:Props) {
  const {api,changes,id,settings,visit}=props;
  const agent=()=>props.roster.find(item=>item.id===id);
  const profile=createAgentProfileQuery(api,changes,id);
  profile.watch();
  const sources=watchAgentQuery(changes,id,()=>api.intakeSources({agent:id}));
  const {data:page,error,refresh:retry}=watchAgentQuery(changes,id,()=>api.inbox({agent:id}));
  const model=createWorkspaceQuery(changes,()=>api.agentModels({id}),event=>event.kind==="preferences" || event.kind==="agents" && (!event.id || event.id===id));
  model.watch();
  const catalog=createWorkspaceQuery(changes,()=>api.models({piOnly:true}),event=>event.kind==="preferences");
  catalog.watch();
  const label:DestinationLabel=choice=>destinationLabel(choice,catalog.error() ? [] : catalog.data());
  const destination=()=>model.error() ? translate("自動実行の設定を読み込めませんでした。") :
    model.data()?.unattended ? label(model.data()!.unattended!) : translate("未選択");
  const [editor, setEditor] = createSignal<{schedule?:Schedule;reminder?:Reminder}>();
  const [moved,setMoved] = createSignal("");
  const [failure, setFailure] = createSignal("");
  const [saving, setSaving] = createSignal(false);
  async function change(id: string, action: TaskRequests["changeSchedule"]["params"]["action"] | "cancelReminder") {
    if (saving()) return;
    setSaving(true);
    setFailure("");
    try {
      if (action === "cancelReminder") await api.cancelReminder({agent:props.id,id});
      else await api.changeSchedule({agent: props.id, id, action});
      if (action === "run") visit({page: "ai", agent: props.id, section: "inbox"});
    } catch (reason) { setFailure(String(reason)); }
    finally { setSaving(false); }
  }
  return <section class="details agent-tasks">
    <div class="agent-task-toolbar">
      <button class="quiet automation-status" onClick={()=>settings("unattended")} aria-description={translate("Bot のモデル")}>
        {agent()?.paused ? translate("自動実行は停止中") : translate("自動実行は有効です")}
        {destination() && <bdi>{destination()}</bdi>}
      </button>
      <button class="primary" onClick={() => setEditor({})}><Plus/>{translate("オートメーションを作成")}</button>
    </div>
    {model.data() && !model.data()!.unattended && <div class="calendar-disabled" role="status">
      <span>{translate("Bot のモデルを選ぶとチャットと自動実行を利用できます。")}</span>
      <button class="quiet" onClick={()=>settings("unattended")}>{translate("モデルを選択")}</button></div>}
    {page()?.calendarEnabled===false && page()!.schedules.some(item=>(item.enabled || item.needsModel) && (item.calendar || item.trigger==="preparation")) &&
      <div class="calendar-disabled"><CalendarOff aria-hidden="true"/><span>{translate("カレンダーがオフのため、予定を使う自動実行は待機しています。")}</span>
        <button class="quiet" onClick={event=>void requestSetting(changes,{page:"calendar"},event.currentTarget)}>{translate("カレンダー設定を開く")}</button></div>}
    {!!page()?.schedules.length && <small>{translate("一時停止すると、待機中のタスクも再開まで保留されます。")}</small>}
    {error() && <div role="alert">{error()}<button onClick={retry}>{translate("再試行")}</button></div>}
    {moved() && <small role="status">{translate("「{0}」にオートメーションを保存しました。",moved())}</small>}
    {failure() && <p role="alert">{failure()}</p>}
    {!page() && !error() && <p role="status">{translate("読み込み中…")}</p>}
    {page() && <ReviewList api={api} changes={changes} id={props.id} name={agent()?.name ?? ""} scheduled={page()!.schedules.some(item=>item.trigger === "rollingReview")}/>}
    {page() && sources.data()?.length===0 && !page()!.schedules.length && !page()!.reminders.length && <div class="empty"><CalendarClock/><b>{translate("オートメーションはありません")}</b>
      {translate("時刻やカレンダーの予定、録音の開始・終了に合わせて、Bot に仕事を依頼できます。")}</div>}
    {page()?.reminders.map(item=><ReminderRow item={item} disabled={saving()} edit={()=>setEditor({reminder:item})} cancel={()=>void change(item.id,"cancelReminder")}/>)}
    {page()?.schedules.map(item => <article class="agent-task">
      <div class="agent-task-meta"><b>{scheduleLabel(item)}</b>
        {!!item.calendar?.conditions?.length && <span>{translate("絞り込みあり")}</span>}
        {sharingScope(item.trigger,item.calendar) && <span aria-description={sharingScope(item.trigger,item.calendar)}>{item.calendar ? translate("予定の名前と日時を共有")
          : item.trigger==="started" || item.trigger==="finished" ? translate("会議名・時刻・ID を送信") : translate("会議内容を共有")}</span>}
        {!item.enabled || agent()?.paused ? <span>{translate("停止中")}</span> : item.due !== null &&
          <time>{translate("次回 {0}", new Date(item.due).toLocaleString(language(), {dateStyle: "medium", timeStyle: "short"}))}</time>}
        {item.needsModel && <span>{translate("Bot のモデルを選択してから、編集画面で保存し直してください。")}</span>}
      </div>
      <p>{item.prompt}</p>
      <div class="actions">
        <button disabled={saving()} onClick={() => setEditor({schedule:item})}>{translate("編集")}</button>
        <button disabled={saving() || item.needsModel} onClick={() => change(item.id, item.enabled ? "pause" : "resume")}>{item.enabled ? translate("一時停止") : translate("再開")}</button>
        {item.due !== null && <button disabled={saving() || agent()?.paused || !item.enabled} onClick={() => change(item.id, "run")}>{translate("今すぐ実行")}</button>}
        <Confirm label={translate("オートメーションを削除")} message={translate("このオートメーションを削除し、待機中のタスクを中止しますか？ 実行中のタスクと履歴は残ります。")}
          disabled={saving()} run={() => void change(item.id, "delete")}/>
      </div>
    </article>)}
    {catalog.error() && <p role="alert">{catalog.error()}<button onClick={catalog.refresh}>{translate("再試行")}</button></p>}
    {sources.error() && <p role="alert">{sources.error()}<button onClick={sources.refresh}>{translate("再試行")}</button></p>}
    {profile.error() && <p role="alert">{profile.error()}<button onClick={profile.refresh}>{translate("再試行")}</button></p>}
    {sources.data() && profile.data() && <IntakeSources label={label} api={api} changes={changes} agent={profile.data()!} sources={sources.data()!}
      model={model.error() ? undefined : model.data()?.intake}/>}
    {editor() && <AutomationEditor api={api} changes={changes} owner={props.id} profile={profile.data()} roster={props.roster} calendarEnabled={page()?.calendarEnabled}
      {...editor()} close={()=>setEditor(undefined)} saved={name=>{setMoved(name);setEditor(undefined);}}/>}
  </section>;
}

type RowProps = {item:Reminder; edit:()=>void; cancel:()=>void; disabled:boolean};

export function ReminderRow(props:RowProps) {
  const {item,edit,cancel}=props;
  return <article class="agent-task reminder">
    <div class="agent-task-meta"><Bell/><b>{translate("一度だけ")}</b>
      <time datetime={new Date(item.at).toISOString()}>{date(item.at)}</time></div>
    <p>{item.note}</p>
    <div class="actions"><button disabled={props.disabled} onClick={edit}>{translate("編集")}</button>
      <Confirm label={translate("取り消す")} message={translate("このオートメーションを取り消しますか？")} disabled={props.disabled} run={cancel}/></div>
  </article>;
}
