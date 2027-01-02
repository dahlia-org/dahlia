import { createSignal, Show, untrack } from "solid-js";
import type { AutomationAPI } from "./automation-api";
import { isMeetingSignal, runsInHome, weekdays, type Reminder, type Schedule } from "../../contract/tasks";
import type { PersonalSchedule } from "../../contract/tasks";
import { Bot } from "@lucide/solid";
import { AutomationPicker, AutomationTrigger, type TriggerKind } from "./AutomationPicker";
import { IntakeEditor, type TriggerDraft } from "./intake/IntakeEditor";
import { EditorDialog } from "../EditorDialog";
import { language, translate } from "../language-core";
import { CalendarRuleEditor, createCalendarRuleEditor } from "./CalendarRuleEditor";
import { createWorkspaceQuery } from "../workspace-query";
import { createAgentProfileQuery } from "./agent-queries";
import { canRecordIntake } from "../../contract/agent-tools";
import type { Agent, AgentIdentity } from "../../contract/assistant";
import { localTime, reminderDisclosure, reminderLimit } from "./reminder-options";
import { calendarEventLabel, calendarEventNames, clockTime, scheduleLabel, sharingScope, triggers, usesClock } from "./schedule-options";
import { TriggerConditions } from "./TriggerConditions";
import { calendarEvents, calendarFields, validEventLead, type CalendarCondition, type CalendarEvent } from "../../contract/calendar-signals";
import { CronFields, createCronPreview } from "./CronFields";
import "./automation-editor.css";

const names={...triggers,once:"一度だけ",hourly:"毎時",weekly:"毎週",event:"アプリ内イベント"} as const;
type Choice=keyof typeof names;
type Timing=Exclude<Choice,"once">;
const timings:readonly Timing[]=["hourly","daily","weekday","weekly","cron","event"];
const recordingEvents=["started","finished"] as const;

type Props = {
  api:AutomationAPI; changes:EventTarget; owner:string; roster?:AgentIdentity[];profile?:Agent; calendarEnabled?:boolean;
  schedule?:Schedule; personal?:PersonalSchedule; reminder?:Reminder; close:()=>void; saved:(name:string,id?:string)=>void;
};

export function AutomationEditor(props:Props) {
  const {api,changes,owner,schedule:existing,personal,reminder,close,saved}=untrack(()=>({...props}));
  const schedule=existing ?? personal;
  const savedEvent=schedule?.trigger==="calendar" ? schedule.calendar?.eventAt : undefined;
  const [kind,setKind]=createSignal<TriggerKind>(savedEvent ? "calendar" : "schedule");
  const calendarEvent=()=>kind()==="calendar";
  const [eventAt,setEventAt]=createSignal<CalendarEvent>(savedEvent ?? "start");
  const [conditions,setConditions]=createSignal<CalendarCondition[]>(schedule?.calendar?.conditions ?? []);
  const savedLead=savedEvent==="before" ? schedule?.calendar?.leadHours : undefined;
  const inHours=savedLead!==undefined && Number.isInteger(savedLead);
  const [unit,setUnit]=createSignal(inHours ? "hours" : "minutes");
  const [amount,setAmount]=createSignal(String(inHours ? savedLead : Math.round((savedLead ?? 0.5)*60)));
  const leadAmount=()=>Number(amount());
  const leadHours=()=>eventAt()==="before" ? leadAmount()/(unit()==="hours" ? 1 : 60) : undefined;
  const validLead=()=>validEventLead(eventAt(),leadHours()) && (eventAt()!=="before" || Number.isInteger(leadAmount()));
  const [drafts,remember]=createSignal<Partial<Record<TriggerKind,TriggerDraft>>>({});
  const [agent,select]=createSignal(owner);
  const bot=()=>props.roster?.find(item=>item.id===agent());
  const state=createWorkspaceQuery(changes,async()=> {
    const id=agent();
    return {id,model:await api.agentModels({id})};
  },event=>event.kind==="preferences" || event.kind==="agents" && (!event.id || event.id===agent()));
  state.watch(agent);
  const model=()=>!state.error() && state.data()?.id===agent() ? state.data()?.model : undefined;
  const [name, setName] = createSignal(schedule?.name ?? "");
  const initialPrompt=schedule?.prompt ?? reminder?.note ?? "";
  const [prompt, setPrompt] = createSignal(initialPrompt);
  const [oneTime,setOnce]=createSignal(!!reminder || !!personal?.at);
  const once=()=>oneTime() && !calendarEvent();
  const start = localTime(reminder?.at ?? personal?.at ?? Date.now()+3600000);
  const [when,setWhen] = createSignal(start);
  const weekly=weekdays.find(item=>item===schedule?.trigger);
  const [day,setDay]=createSignal(weekly ?? "monday");
  const recording=recordingEvents.find(item=>item===schedule?.trigger);
  const [recordingEvent,setRecordingEvent]=createSignal(recording ?? "started");
  const initial=weekly ? "weekly" : recording ? "event" : schedule?.cron==="0 * * * *" ? "hourly" : schedule?.trigger ?? "daily";
  // Keep a specialized schedule editable without offering its trigger on new automations.
  const timingOptions:readonly Timing[]=timings.includes(initial) ? timings : [...timings,initial];
  // A saved reminder or schedule keeps its storage, so only a new automation can switch between them.
  const choices=():readonly Choice[]=>reminder ? ["once"] : existing ? timingOptions : ["once",...timingOptions.filter(value=>agent() || value!=="event")];
  const [timing,setTiming]=createSignal<Timing>(initial);
  function trigger() {
    const value=timing();
    return calendarEvent() ? "calendar" : value==="weekly" ? day() : value==="hourly" ? "cron" : value==="event" ? recordingEvent() : value;
  }
  const [expression,setExpression]=createSignal(schedule?.cron ?? "0 9 * * 1-5");
  const cron=()=>calendarEvent() ? undefined : timing()==="hourly" ? "0 * * * *" : timing()==="cron" ? expression().trim() : undefined;
  const preview=createCronPreview(api,()=>once() ? undefined : cron());
  const [interval, setInterval] = createSignal(String(schedule?.trigger === "interval" ? schedule.minutes : 60));
  const [time, setTime] = createSignal(clockTime(schedule && usesClock(schedule.trigger) ? schedule.minutes : 540));
  const legacyCalendar=createCalendarRuleEditor(schedule?.calendar);
  const acceptedOnly=()=>eventAt()!=="invitation" && legacyCalendar.timing().acceptedOnly;
  const calendar=()=>calendarEvent() ? {
    value:{eventAt:eventAt(),leadHours:leadHours(),conditions:conditions().length ? conditions() : undefined,acceptedOnly:acceptedOnly()},
    changed:acceptedOnly()!==!!schedule?.calendar?.acceptedOnly || eventAt()!==savedEvent || leadHours()!==savedLead || JSON.stringify(conditions())!==JSON.stringify(schedule?.calendar?.conditions ?? []),
    valid:validLead() && conditions().every(row=>row.value.trim()),
  } : legacyCalendar.read();
  const home=()=>runsInHome(trigger());
  const isolated=existing?.homeContext===0 || reminder?.homeContext===0;
  const usesModel=()=>!isMeetingSignal(trigger());
  const automatic=()=>model()?.unattended;
  const unassigned=()=>!!agent() && usesModel() && automatic()===null;
  const event = ()=>!usesClock(trigger()) && trigger() !== "interval";
  const scope = ()=>sharingScope(trigger());
  const promptLabel=()=>translate(isMeetingSignal(trigger()) && !once() ? "合図に添える指示" : "実行する指示");
  const minutes = ()=>event() ? 0 : trigger() === "interval" ? Number(interval()) : Number(time().slice(0, 2)) * 60 + Number(time().slice(3));
  const editedRun=()=>agent()!==owner || prompt()!==initialPrompt || trigger()!==(schedule?.trigger ?? "daily") ||
    cron()!==schedule?.cron || minutes()!==(schedule?.minutes ?? 540) || (trigger()==="calendar" && calendar().changed);
  const at = ()=>when()===start ? reminder?.at ?? personal?.at ?? Date.parse(when()) : Date.parse(when());
  const validTime = ()=>personal?.due===at() && personal.at===at() || Number.isFinite(at()) && at()>Date.now() && localTime(at())===when();
  const length = ()=>Array.from(prompt()).length;
  const editedReminder = ()=>agent()!==owner || prompt()!==initialPrompt || when()!==start;
  async function save() {
    if (!agent() && !existing && !reminder && !calendarEvent()) {
      await api.savePersonalSchedule({name:name(),trigger:once() ? "daily" : trigger(),cron:once() ? undefined : cron(),minutes:minutes(),prompt:prompt(),
        at:once() ? at() : undefined,previous:personal && {id:personal.id,revision:personal.revision}});
      saved(owner ? translate("個人チャット") : "");
      return;
    }
    const target=bot();
    if (!target) return;
    if (once()) {
      if (at()<=Date.now()) throw new Error(translate("これからの日時を指定してください。"));
      await api.saveReminder({agent:agent(),replace:reminder?.id,at:at(),note:prompt()});
    } else await api.schedule({agent:agent(),id:existing?.id,previous:existing,name:name(),trigger:trigger(),cron:cron(),minutes:minutes(),prompt:prompt(),
      calendar:trigger()==="calendar" ? calendar().value : undefined,expectedAutomatic:automatic()});
    saved(target.id!==owner ? target.name : "",target.id);
  }
  const invalid=()=>once() ? !validTime() || (!!agent() && (!editedReminder() || length()>reminderLimit))
    : (trigger()==="cron" && !preview()) || (!!agent() && usesModel() && automatic()===undefined) || (trigger()==="calendar" && !calendar().valid);
  const external=()=>kind()!=="schedule";
  const intake=()=>external() && !calendarEvent();
  const heading=()=>(external() || !once() || !agent()) ? <input class="automation-name" aria-label={translate("オートメーション名（任意）")}
    placeholder={translate("オートメーション名（任意）")} value={name()} maxlength={80} onInput={event=>setName(event.currentTarget.value)}/> : undefined;
  const source=()=><AutomationTrigger kind={kind()} change={reminder || schedule ? undefined : setKind}/>;
  const botPicker=()=><label class="automation-bot"><Bot aria-hidden="true"/><select aria-label="Bot" value={agent()} required={external()} disabled={!!reminder || !!personal}
    onChange={event=>{
      select(event.currentTarget.value);
      if (!event.currentTarget.value && timing()==="event") setTiming("daily");
    }}>
    {!existing && !reminder && <option value="" disabled={external()}>{translate(external() ? "Bot を選択（必須）" : "Bot なし")}</option>}
    {props.roster?.map(item=><option value={item.id}>{item.name}</option>)}</select></label>;
  const dirty=()=>(once() ? editedReminder() : editedRun()) || name()!==(schedule?.name ?? "") || (!!personal && !!personal.at!==once()) || Object.keys(drafts()).length>0;
  function externalEditor() {
    const type=untrack(kind),id=untrack(agent);
    if (type==="schedule" || type==="calendar") return;
    const selected=createAgentProfileQuery(api,changes,id);
    selected.watch(()=>!!id && (id!==owner || !props.profile));
    const profile=()=>id===owner && props.profile || selected.data();
    const restricted=()=>!profile() || !canRecordIntake(profile()?.bundle?.tools,profile()?.workerDenied);
    return <IntakeEditor api={api} changes={changes} agent={id} model={model()?.intake}
      restricted={!!id && restricted()} profileError={selected.error()} retryProfile={selected.refresh} pending={!!id && !profile() && !selected.error()}
      create={{kind:type,heading,source,botPicker,name,dirty,draft:()=>drafts()[type],
        change:draft=>remember(current=>({...current,[type]:draft})),saved:()=>saved(id!==owner ? bot()?.name ?? "" : "",id)}} close={close}/>;
  }
  const choice=()=>once() ? "once" : timing();
  const summary=()=>calendarEvent() ? calendarEventLabel(eventAt(),validLead() ? leadHours() : undefined) : once() ? when().replace("T"," ") || translate("一度だけ") : timing()==="hourly" ? translate("毎時") :
    timing()==="cron" ? expression() || translate("カスタム cron") :
    scheduleLabel({trigger:trigger(),minutes:minutes(),prompt:""});
  return <Show when={intake()} fallback={<EditorDialog title={translate(schedule || reminder ? "オートメーションを編集" : "オートメーションを作成")} close={close} heading={heading()} submit={schedule || reminder ? translate("保存") : translate("作成")}
    dirty={dirty()} save={save} disabled={((!!agent() || calendarEvent()) && !bot()) || !prompt().trim() || invalid() || (!once() && usesClock(trigger()) && !time())}>
    <div class="automation-editor">
      <div class="automation-selectors">
        {source()}
        {calendarEvent() ? <AutomationPicker<CalendarEvent> label={translate("タイミング")} value={eventAt()} options={calendarEvents}
          summary={summary()} optionLabel={key=>translate(calendarEventNames[key])} onSelect={setEventAt} keepOpen={key=>key==="before"}>
          {eventAt()==="before" && <div class="automation-options">
            <div class="calendar-lead">
              <label for="calendar-lead">{translate("予定開始の")}</label>
              <input id="calendar-lead" type="number" required min={1} max={unit()==="hours" ? 167 : 10079} step={1}
                value={amount()} aria-invalid={!validLead() ? "true":"false"} onInput={event=>setAmount(event.currentTarget.value)}/>
              <select aria-label={translate("時間の単位")} value={unit()} onChange={event=>setUnit(event.currentTarget.value)}>
                <option value="minutes">{translate("分前")}</option>
                <option value="hours">{translate("時間前")}</option>
              </select>
            </div>
          </div>}
        </AutomationPicker> :
        <AutomationPicker<Choice> label={translate("タイミング")} value={choice()} options={choices()} summary={summary()}
          optionLabel={key=>translate(names[key])} onSelect={reminder ? undefined : next=>{
            setOnce(next==="once");
            if (next!=="once") setTiming(next);
          }}>
          <div class="automation-options">
            {once() ? <>
              <label>{translate("実行日時")}<input required type="datetime-local" value={when()} onInput={event=>setWhen(event.currentTarget.value)}/></label>
              {!validTime() ? <small role="alert">{translate("これからの日時を指定してください。")}</small>
                : <small>{translate("日時は {0} で指定します。移動しても実行時刻は変わりません。",Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
            </> : <>
              {timing()==="event" && <label>{translate("イベント")}<select aria-label={translate("イベント")} value={recordingEvent()}
                onChange={event=>setRecordingEvent(recordingEvents[event.currentTarget.selectedIndex]!)}>
                {recordingEvents.map(value=><option value={value}>{translate(triggers[value])}</option>)}
              </select></label>}
              {timing()==="weekly" && <label>{translate("曜日")}<select value={day()} onChange={event=>setDay(weekdays[event.currentTarget.selectedIndex]!)}>
                {weekdays.map((value,index)=><option value={value}>{new Date(2023,0,index+1).toLocaleDateString(language(),{weekday:"long"})}</option>)}
              </select></label>}
              {timing()==="cron" && <CronFields expression={expression()} change={setExpression} preview={preview()}/>}
              {trigger()==="interval" && <label>{translate("間隔（分）")}<input type="number" required min={15} max={525600}
                value={interval()} onInput={change=>setInterval(change.currentTarget.value)}/></label>}
              {usesClock(trigger()) && <label>{translate("実行時刻")}<input type="time" required value={time()} onInput={change=>setTime(change.currentTarget.value)}/></label>}
              {(usesClock(trigger()) || trigger()==="cron") && <small>{translate("Mac の現地時刻：{0}",Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
            </>}
          </div>
        </AutomationPicker>}
      </div>
      {once() && !validTime() && <small role="alert">{translate("これからの日時を指定してください。")}</small>}
      {calendarEvent() && !validLead() && <small role="alert">{translate("1分以上7日未満の整数を入力してください。")}</small>}
      {!once() && trigger()==="cron" && preview()===null && <small role="alert">{translate("cron 式を確認してください。")}</small>}
      {!once() && trigger()==="calendar" && !calendarEvent() && <CalendarRuleEditor editor={legacyCalendar}/>}
      {calendarEvent() && <div class="trigger-conditions">
        {eventAt()!=="invitation" && <label><input type="checkbox" checked={acceptedOnly()}
          onInput={event=>legacyCalendar.update({acceptedOnly:event.currentTarget.checked})}/>{translate("承諾した予定だけ")}</label>}
        {!!conditions().length && <small>{translate("すべての条件に合う予定だけが対象です。")}</small>}
        <TriggerConditions fields={calendarFields} conditions={conditions()} defaultField="title" change={setConditions}/>
      </div>}
      <textarea autofocus aria-label={promptLabel()} placeholder={promptLabel()} rows={7} required maxlength={32000}
        value={prompt()} onInput={change=>setPrompt(change.currentTarget.value)}/>
      {once() && agent() && <small class="reminder-length" role={length()>reminderLimit ? "alert" : undefined}>{length()} / {reminderLimit}</small>}
      <div class="trigger-target">{botPicker()}</div>
      {!agent() && !calendarEvent() && <small class="automation-route">{translate("チャットの既定モデルで毎回新しい個人チャットを開始します。")}</small>}
      {isolated && (once() || home()) && <small class="automation-route">{translate("移行した予定はホームチャットの履歴やメモリーを使いません。ホームで実行するには新しく作成してください。")}</small>}
      {!isolated && once() && agent() && <small>{translate(reminderDisclosure)}</small>}
      {!once() && <>
        {props.calendarEnabled===false && !unassigned() && (trigger()==="calendar" || trigger()==="preparation") &&
            <small role="status">{translate("保存後、設定でカレンダーを有効にすると予定の確認が始まります。")}</small>}
        {trigger()==="preparation" && <small>{translate("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
        {!isolated && home() && agent() && !calendarEvent() && <small class="automation-route">{translate("Bot のホームチャットで実行します。新着の確認には Slack または Gmail を選んでください。")}</small>}
        {agent() && usesModel() && state.error() && <small role="alert">{translate("自動実行の設定を読み込めませんでした。")}
            <button type="button" onClick={state.refresh}>{translate("再試行")}</button></small>}
        {unassigned() && <small>{translate("モデル未選択のため停止状態で保存します。モデルを選択し、オートメーションを保存し直してから再開してください。")}</small>}
        {calendarEvent() ? <small class="automation-disclosure" role="status">{translate(eventAt()==="invitation"
          ? "選択中のカレンダーで、初回の同期が完了した後に新たに見つかった未回答の招待ごとに実行します。今後7日間にかかる予定を同期のたびに比べるため、招待が届いた時刻ちょうどには実行しません。終日・不在の予定は除き、予定の名前と日時をモデルに送ります。"
          : "選択中のカレンダーの予定ごとに実行します。終日・不在・辞退した予定は除き、予定の名前と日時をモデルに送ります。")}</small>
          : scope() && <small class="automation-disclosure" role="status">{scope()}</small>}
        {isMeetingSignal(trigger()) && <small>{translate("イベントに記録します。タスクを自動で始めたり、文字起こしや要約を添えたりしません。")}</small>}
        {existing && editedRun() && <small>{translate("変更を保存すると、このオートメーションで待機中のタスクは中止されます。")}</small>}
      </>}
      <details class="automation-more"><summary>{translate("詳細設定")}</summary>
        <small>{translate("アプリ起動中、録音・文字起こしが終わってから実行します。")}</small>
      </details>
    </div>
  </EditorDialog>}>
    <Show when={kind()+":"+agent()} keyed>{_=>externalEditor()}</Show>
  </Show>;
}
