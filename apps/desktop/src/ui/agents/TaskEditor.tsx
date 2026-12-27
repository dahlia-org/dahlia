import { useContext, useState } from "react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { workerMeetingTools } from "../../contract/agent-tools";
import type { AutomationRoute } from "../../contract/automation";
import { sameChoice } from "../../contract/agent-model";
import type { ModelChoice } from "../../contract/provider";
import { isMeetingSignal, routable, type Schedule, type Trigger } from "../../contract/tasks";
import { translate } from "../language";
import { meetingAccessDescription } from "../meeting-access";
import { EditorDialog } from "../EditorDialog";
import { ModelCatalog } from "../model-catalog";
import { destinationLabel, resolveDestination } from "../reasoning";
import { BotModel } from "./BotModel";
import { RouteFields } from "./RouteFields";
import { routeSharing, sameRoute, scheduleRecipient, scheduleRoute, type BotThreads } from "./automation-route";
import { CalendarRuleEditor, useCalendarRule } from "./CalendarRuleEditor";
import { clockTime, sharingScope, triggers, usesClock } from "./schedule-options";

type Props = {
  api: Client; agent: Agent; automatic?:ModelChoice|null; calendarEnabled?:boolean; threads?:BotThreads; initial: "once" | "new" | Schedule; close: () => void; saved: () => void;
};

export function TaskEditor({api, agent, automatic, calendarEnabled, threads, initial, close, saved}: Props) {
  const schedule = typeof initial === "string" ? undefined : initial;
  const once = initial === "once";
  const [name, setName] = useState(schedule?.name ?? "");
  const [prompt, setPrompt] = useState(schedule?.prompt ?? "");
  const [trigger, setTrigger] = useState<Trigger>(schedule?.trigger ?? "daily");
  const [interval, setInterval] = useState(String(schedule?.trigger === "interval" ? schedule.minutes : 60));
  const [time, setTime] = useState(clockTime(schedule && usesClock(schedule.trigger) ? schedule.minutes : 540));
  const [consent, setConsent] = useState<string>();
  const calendar=useCalendarRule(schedule?.calendar);
  const models=useContext(ModelCatalog) ?? {error:"",retry:()=>{}};
  const catalog=models.catalog;
  const [route,setRoute] = useState<AutomationRoute | undefined>(schedule ? schedule.route : scheduleRoute);
  const [model,setModel] = useState<ModelChoice | undefined>(schedule?.destination);
  const [routeConsent,setRouteConsent] = useState<string>();
  const automated = !once && routable(trigger);
  const savedRoute = automated ? route : undefined;
  const savedModel = automated ? model : undefined;
  const modelChanged = !sameChoice(savedModel ?? null,schedule?.destination ?? null);
  const choice=savedModel ?? automatic;
  const destination=automatic ? destinationLabel(automatic,catalog) : translate(automatic===null ? "未選択" : "読み込み中…");
  const recipient=savedModel ? destinationLabel(savedModel,catalog) : destination;
  const usesModel=!once && !isMeetingSignal(trigger);
  const unresolved=usesModel && (choice===undefined || !!choice && !resolveDestination(choice,catalog));
  const recipientKey=JSON.stringify([choice,recipient]);
  const unassigned = !!savedRoute && choice===null;
  const sharesBot = !!savedRoute && !unassigned && (!sameRoute(savedRoute,schedule?.route) || modelChanged || !schedule?.destination);
  const tools = workerMeetingTools(agent.bundle?.tools,agent.workerDenied);
  const reviewKey = JSON.stringify([agent.id,agent.revision,tools]);
  const [approvedScope,approve] = useState<string>();
  const sharing = !!tools.length && approvedScope===reviewKey;
  const event = !usesClock(trigger) && trigger !== "interval";
  const scope = sharingScope(trigger);
  const promptLabel=translate(isMeetingSignal(trigger) ? "合図に添える指示" : "実行する指示");
  const minutes = event ? 0 : trigger === "interval" ? Number(interval) : Number(time.slice(0, 2)) * 60 + Number(time.slice(3));
  const changedRun = prompt !== (schedule?.prompt ?? "") || trigger !== (schedule?.trigger ?? "daily") || minutes !== (schedule?.minutes ?? 540)
    || (trigger==="calendar" && calendar.changed) || modelChanged || !!schedule && !sameRoute(savedRoute,schedule.route);
  const dirty = changedRun || name !== (schedule?.name ?? "");
  const title = once ? translate("タスクを依頼") : schedule ? translate("予定を編集") : translate("予定を追加");
  async function save() {
    if (once) await api.assignTask({agent: agent.id, prompt, meetingTools:sharing ? tools : undefined});
    else await api.schedule({agent: agent.id, id: schedule?.id, previous:schedule, name, trigger, minutes, prompt,calendar:trigger==="calendar" ? calendar.value : undefined,
      route:savedRoute, destination:savedModel, expectedAutomatic:savedModel ? undefined : automatic});
    saved();
  }
  return <EditorDialog title={title} submit={schedule ? translate("保存") : title} close={close} dirty={dirty} save={save}
    disabled={!prompt.trim() || (automated && !!schedule?.needsModel && !model && !unassigned) || unresolved || (!!scope && changedRun && consent!==recipientKey) || (sharesBot && routeConsent!==recipientKey) || (trigger==="calendar" && !calendar.valid) || (once && (agent.paused || agent.workerDenied === null))}>
    <b>{agent.name}</b>
    {!once && <label>{translate("予定名（任意）")}<input value={name} maxLength={80} onChange={event=>setName(event.target.value)}/></label>}
    {!once && <div className={event ? undefined : "agent-identity"}>
      <label>{translate("実行条件")}<select aria-label={translate("実行条件")} value={trigger} onChange={change => {
        setTrigger(change.target.value as Trigger);
        setConsent(undefined);
      }}>{Object.entries(triggers).map(([value, label]) => <option key={value} value={value}>{translate(label)}</option>)}</select></label>
      {!event && (trigger === "interval" ? <label>{translate("間隔（分）")}<input type="number" required min={15} max={525600}
        value={interval} onChange={change => setInterval(change.target.value)}/></label>
        : <label>{translate("実行時刻")}<input type="time" required value={time} onChange={change => setTime(change.target.value)}/></label>)}
    </div>}
    {trigger==="calendar" && <CalendarRuleEditor editor={calendar} resetConsent={()=>setConsent(undefined)}/>}
    {calendarEnabled===false && !unassigned && (trigger==="calendar" || trigger==="preparation") &&
      <small role="status">{translate("保存後、設定でカレンダーを有効にすると予定の確認が始まります。")}</small>}
    {!once && (usesClock(trigger) || trigger==="calendar") && <small>{translate("Mac の現地時刻（{0}）に合わせます。移動しても同じ日には繰り返しません。", Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
    <label>{promptLabel}<textarea autoFocus aria-label={promptLabel} rows={trigger==="calendar" ? 3 : 6} required maxLength={32000}
      value={prompt} onChange={change => setPrompt(change.target.value)}/></label>
    <small>{translate(isMeetingSignal(trigger) ? "イベントに記録します。タスクを自動で始めたり、文字起こしや要約を添えたりしません。"
      : savedRoute ? "アプリ起動中、録音・文字起こしが終わってから実行します。" : "アプリ起動中、録音・文字起こしが終わってから実行します。指示と役割を設定中のモデルに送ります。メモリーは送りません。")}</small>
    {automated && <>
      <BotModel label={translate("モデル")} models={models} value={model} fallback={schedule?.needsModel ? undefined : automatic}
        empty={schedule?.needsModel ? translate("モデルを選択") : translate("自動実行のモデル（{0}）",destination)}
        choose={item=>{setModel(item);setConsent(undefined);setRouteConsent(undefined);}}/>
      {savedRoute && choice!==undefined && <small>{scheduleRecipient(!unassigned)}</small>}
      <RouteFields route={route} fallback={scheduleRoute} threads={threads} legacy={!!schedule && !schedule.route}
        change={next=>{setRoute(next);setConsent(undefined);setRouteConsent(undefined);}}/>
    </>}
    {once && (tools.length ? <label className="agent-sharing"><input type="checkbox" checked={sharing}
      onChange={event=>approve(event.target.checked ? reviewKey : undefined)}/>
      {translate("今回だけ全会議の読み取りを許可")}<small>{meetingAccessDescription(tools)}</small></label>
      : <small>{agent.workerDenied === null ? translate("禁止設定を読み込めません。再設定するまでタスクは実行できません。")
        : translate("このタスクでは会議検索が禁止されています。")}</small>)}
    {trigger === "preparation" && <small>{translate("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
    {scope && changedRun && <label className="agent-sharing"><input type="checkbox" required disabled={unresolved} checked={consent===recipientKey} onChange={change => setConsent(change.target.checked ? recipientKey : undefined)}/>{scope}
      {usesModel && <small>{translate("送信先：{0}",recipient)}</small>}</label>}
    {sharesBot && savedRoute && <label className="agent-sharing"><input type="checkbox" required disabled={unresolved} checked={routeConsent===recipientKey}
      onChange={change => setRouteConsent(change.target.checked ? recipientKey : undefined)}/>{routeSharing(savedRoute,recipient)}</label>}
    {schedule && changedRun && <small>{translate("変更を保存すると、この予定で待機中のタスクは中止されます。")}</small>}
  </EditorDialog>;
}
