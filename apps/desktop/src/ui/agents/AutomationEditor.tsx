import { useState } from "react";
import type { Client } from "../../contract/api";
import { isMeetingSignal, runsInHome, weekdays, type Reminder, type Schedule } from "../../contract/tasks";
import type { PersonalSchedule } from "../../contract/tasks";
import { Bot } from "lucide-react";
import { AutomationPicker, AutomationTrigger, type TriggerKind } from "./AutomationPicker";
import { IntakeEditor, type TriggerDraft } from "./intake/IntakeEditor";
import { EditorDialog } from "../EditorDialog";
import { language, translate } from "../language";
import { CalendarRuleEditor, useCalendarRule } from "./CalendarRuleEditor";
import { useAgentModels } from "./automation-model";
import { localTime, reminderDisclosure, reminderLimit } from "./Reminders";
import { calendarEventLabel, calendarEventNames, clockTime, scheduleLabel, sharingScope, triggers, usesClock } from "./schedule-options";
import { TriggerConditions } from "./TriggerConditions";
import { calendarEvents, calendarFields, validEventLead, type CalendarCondition, type CalendarEvent } from "../../contract/calendar-signals";
import { CronFields, useCronPreview } from "./CronFields";
import "./automation-editor.css";

const names={...triggers,once:"一度だけ",hourly:"毎時",weekly:"毎週",event:"アプリ内イベント"} as const;
type Choice=keyof typeof names;
type Timing=Exclude<Choice,"once">;
const timings:readonly Timing[]=["hourly","daily","weekday","weekly","cron","event"];
const recordingEvents=["started","finished"] as const;

type Props = {
  api:Client; changes:EventTarget; owner:string; roster?:{id:string;name:string}[]; calendarEnabled?:boolean;
  schedule?:Schedule; personal?:PersonalSchedule; reminder?:Reminder; close:()=>void; saved:(name:string,id?:string)=>void;
};

export function AutomationEditor({api,changes,owner,roster,calendarEnabled,schedule:existing,personal,reminder,close,saved}:Props) {
  const schedule=existing ?? personal;
  const savedEvent=schedule?.trigger==="calendar" ? schedule.calendar?.eventAt : undefined;
  const [kind,setKind]=useState<TriggerKind>(savedEvent ? "calendar" : "schedule");
  const calendarEvent=kind==="calendar";
  const [eventAt,setEventAt]=useState<CalendarEvent>(savedEvent ?? "start");
  const [conditions,setConditions]=useState<CalendarCondition[]>(schedule?.calendar?.conditions ?? []);
  const savedLead=savedEvent==="before" ? schedule?.calendar?.leadHours : undefined;
  const inHours=savedLead!==undefined && Number.isInteger(savedLead);
  const [unit,setUnit]=useState(inHours ? "hours" : "minutes");
  const [amount,setAmount]=useState(String(inHours ? savedLead : Math.round((savedLead ?? 0.5)*60)));
  const leadAmount=Number(amount);
  const leadHours=eventAt==="before" ? leadAmount/(unit==="hours" ? 1 : 60) : undefined;
  const validLead=validEventLead(eventAt,leadHours) && (eventAt!=="before" || Number.isInteger(leadAmount));
  const [drafts,remember]=useState<Partial<Record<TriggerKind,TriggerDraft>>>({});
  const [agent,select]=useState(owner);
  const bot=roster?.find(item=>item.id===agent);
  const state=useAgentModels(api,changes,agent || undefined);
  const [name, setName] = useState(schedule?.name ?? "");
  const initialPrompt=schedule?.prompt ?? reminder?.note ?? "";
  const [prompt, setPrompt] = useState(initialPrompt);
  const [oneTime,setOnce]=useState(!!reminder || !!personal?.at);
  const once=oneTime && !calendarEvent;
  const [start] = useState(()=>localTime(reminder?.at ?? personal?.at ?? Date.now()+3600000));
  const [when,setWhen] = useState(start);
  const weekly=weekdays.find(item=>item===schedule?.trigger);
  const [day,setDay]=useState(weekly ?? "monday");
  const recording=recordingEvents.find(item=>item===schedule?.trigger);
  const [recordingEvent,setRecordingEvent]=useState(recording ?? "started");
  const initial=weekly ? "weekly" : recording ? "event" : schedule?.cron==="0 * * * *" ? "hourly" : schedule?.trigger ?? "daily";
  // Keep a specialized schedule editable without offering its trigger on new automations.
  const timingOptions:readonly Timing[]=timings.includes(initial) ? timings : [...timings,initial];
  // A saved reminder or schedule keeps its storage, so only a new automation can switch between them.
  const choices:readonly Choice[]=reminder ? ["once"] : existing ? timingOptions : ["once",...timingOptions.filter(value=>agent || value!=="event")];
  const [timing,setTiming]=useState<Timing>(initial);
  const trigger=calendarEvent ? "calendar" : timing==="weekly" ? day : timing==="hourly" ? "cron" : timing==="event" ? recordingEvent : timing;
  const [expression,setExpression]=useState(schedule?.cron ?? "0 9 * * 1-5");
  const cron=calendarEvent ? undefined : timing==="hourly" ? "0 * * * *" : timing==="cron" ? expression.trim() : undefined;
  const preview=useCronPreview(api,cron);
  const [interval, setInterval] = useState(String(schedule?.trigger === "interval" ? schedule.minutes : 60));
  const [time, setTime] = useState(clockTime(schedule && usesClock(schedule.trigger) ? schedule.minutes : 540));
  const legacyCalendar=useCalendarRule(schedule?.calendar);
  const acceptedOnly=eventAt!=="invitation" && legacyCalendar.timing.acceptedOnly;
  const calendar=calendarEvent ? {
    value:{eventAt,leadHours,conditions:conditions.length ? conditions : undefined,acceptedOnly},
    changed:acceptedOnly!==!!schedule?.calendar?.acceptedOnly || eventAt!==savedEvent || leadHours!==savedLead || JSON.stringify(conditions)!==JSON.stringify(schedule?.calendar?.conditions ?? []),
    valid:validLead && conditions.every(row=>row.value.trim()),
  } : legacyCalendar;
  const home=runsInHome(trigger);
  const isolated=existing?.homeContext===0 || reminder?.homeContext===0;
  const usesModel=!isMeetingSignal(trigger);
  const automatic=state.failed ? undefined : state.current?.unattended;
  const unassigned=!!agent && usesModel && automatic===null;
  const event = !usesClock(trigger) && trigger !== "interval";
  const scope = sharingScope(trigger);
  const promptLabel=translate(isMeetingSignal(trigger) && !once ? "合図に添える指示" : "実行する指示");
  const minutes = event ? 0 : trigger === "interval" ? Number(interval) : Number(time.slice(0, 2)) * 60 + Number(time.slice(3));
  const editedRun=agent!==owner || prompt!==initialPrompt || trigger!==(schedule?.trigger ?? "daily") ||
    cron!==schedule?.cron || minutes!==(schedule?.minutes ?? 540) || (trigger==="calendar" && calendar.changed);
  const at = when===start ? reminder?.at ?? personal?.at ?? Date.parse(when) : Date.parse(when);
  const validTime = personal?.due===at && personal.at===at || Number.isFinite(at) && at>Date.now() && localTime(at)===when;
  const length = Array.from(prompt).length;
  const editedReminder = agent!==owner || prompt!==initialPrompt || when!==start;
  const title=schedule || reminder ? translate("オートメーションを編集") : translate("オートメーションを作成");
  async function save() {
    if (!agent && !existing && !reminder && !calendarEvent) {
      await api.savePersonalSchedule({name,trigger:once ? "daily" : trigger,cron:once ? undefined : cron,minutes,prompt,
        at:once ? at : undefined,previous:personal && {id:personal.id,revision:personal.revision}});
      saved(owner ? translate("個人チャット") : "");
      return;
    }
    if (!bot) return;
    if (once) {
      if (at<=Date.now()) throw new Error(translate("これからの日時を指定してください。"));
      await api.saveReminder({agent,replace:reminder?.id,at,note:prompt});
    } else await api.schedule({agent,id:existing?.id,previous:existing,name,trigger,cron,minutes,prompt,
      calendar:trigger==="calendar" ? calendar.value : undefined,expectedAutomatic:automatic});
    saved(agent!==owner ? bot.name : "",agent);
  }
  const invalid=once ? !validTime || (!!agent && (!editedReminder || length>reminderLimit))
    : (trigger==="cron" && !preview) || (!!agent && usesModel && automatic===undefined) || (trigger==="calendar" && !calendar.valid);
  const external=kind!=="schedule";
  const intake=external && !calendarEvent;
  const heading=(external || !once || !agent) ? <input className="automation-name" aria-label={translate("オートメーション名（任意）")}
    placeholder={translate("オートメーション名（任意）")} value={name} maxLength={80} onChange={event=>setName(event.target.value)}/> : undefined;
  const source=<AutomationTrigger kind={kind} change={reminder || schedule ? undefined : setKind}/>;
  const botPicker=<label className="automation-bot"><Bot aria-hidden/><select aria-label="Bot" value={agent} required={external} disabled={!!reminder || !!personal}
    onChange={event=>{
      select(event.target.value);
      if (!event.target.value && timing==="event") setTiming("daily");
    }}>
    {!existing && !reminder && <option value="" disabled={external}>{translate(external ? "Bot を選択（必須）" : "Bot なし")}</option>}
    {roster?.map(item=><option key={item.id} value={item.id}>{item.name}</option>)}</select></label>;
  const dirty=(once ? editedReminder : editedRun) || name!==(schedule?.name ?? "") || (!!personal && !!personal.at!==once) || Object.keys(drafts).length>0;
  if (intake) return <IntakeEditor key={kind+":"+agent} api={api} changes={changes} agent={agent} model={state.current?.intake}
    restricted={false} create={{kind,heading,source,botPicker,name,dirty,draft:drafts[kind],change:draft=>remember({...drafts,[kind]:draft}),
      saved:()=>saved(agent!==owner ? bot?.name ?? "" : "",agent)}} close={close}/>;
  const choice=once ? "once" : timing;
  const summary=calendarEvent ? calendarEventLabel(eventAt,validLead ? leadHours : undefined) : once ? when.replace("T"," ") || translate("一度だけ") : timing==="hourly" ? translate("毎時") :
    timing==="cron" ? expression || translate("カスタム cron") :
    scheduleLabel({trigger,minutes,prompt:""});
  return <EditorDialog title={title} close={close} heading={heading} submit={schedule || reminder ? translate("保存") : translate("作成")}
    dirty={dirty} save={save} disabled={((!!agent || calendarEvent) && !bot) || !prompt.trim() || invalid || (!once && usesClock(trigger) && !time)}>
    <div className="automation-editor">
      <div className="automation-selectors">
        {source}
        {calendarEvent ? <AutomationPicker<CalendarEvent> label={translate("タイミング")} value={eventAt} options={calendarEvents}
          summary={summary} optionLabel={key=>translate(calendarEventNames[key])} onSelect={setEventAt} keepOpen={key=>key==="before"}>
          {eventAt==="before" && <div className="automation-options">
            <div className="calendar-lead">
              <label htmlFor="calendar-lead">{translate("予定開始の")}</label>
              <input id="calendar-lead" type="number" required min={1} max={unit==="hours" ? 167 : 10079} step={1}
                value={amount} aria-invalid={!validLead} onChange={event=>setAmount(event.target.value)}/>
              <select aria-label={translate("時間の単位")} value={unit} onChange={event=>setUnit(event.target.value)}>
                <option value="minutes">{translate("分前")}</option>
                <option value="hours">{translate("時間前")}</option>
              </select>
            </div>
          </div>}
        </AutomationPicker> :
        <AutomationPicker<Choice> label={translate("タイミング")} value={choice} options={choices} summary={summary}
          optionLabel={key=>translate(names[key])} onSelect={reminder ? undefined : next=>{
            setOnce(next==="once");
            if (next!=="once") setTiming(next);
          }}>
          <div className="automation-options">
            {once ? <>
              <label>{translate("実行日時")}<input required type="datetime-local" value={when} onChange={event=>setWhen(event.target.value)}/></label>
              {!validTime ? <small role="alert">{translate("これからの日時を指定してください。")}</small>
                : <small>{translate("日時は {0} で指定します。移動しても実行時刻は変わりません。",Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
            </> : <>
              {timing==="event" && <label>{translate("イベント")}<select aria-label={translate("イベント")} value={recordingEvent}
                onChange={event=>setRecordingEvent(recordingEvents[event.target.selectedIndex]!)}>
                {recordingEvents.map(value=><option key={value} value={value}>{translate(triggers[value])}</option>)}
              </select></label>}
              {timing==="weekly" && <label>{translate("曜日")}<select value={day} onChange={event=>setDay(weekdays[event.target.selectedIndex]!)}>
                {weekdays.map((value,index)=><option key={value} value={value}>{new Date(2023,0,index+1).toLocaleDateString(language(),{weekday:"long"})}</option>)}
              </select></label>}
              {timing==="cron" && <CronFields expression={expression} change={setExpression} preview={preview}/>}
              {trigger==="interval" && <label>{translate("間隔（分）")}<input type="number" required min={15} max={525600}
                value={interval} onChange={change=>setInterval(change.target.value)}/></label>}
              {usesClock(trigger) && <label>{translate("実行時刻")}<input type="time" required value={time} onChange={change=>setTime(change.target.value)}/></label>}
              {(usesClock(trigger) || trigger==="cron") && <small>{translate("Mac の現地時刻：{0}",Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
            </>}
          </div>
        </AutomationPicker>}
      </div>
      {once && !validTime && <small role="alert">{translate("これからの日時を指定してください。")}</small>}
      {calendarEvent && !validLead && <small role="alert">{translate("1分以上7日未満の整数を入力してください。")}</small>}
      {!once && trigger==="cron" && preview===null && <small role="alert">{translate("cron 式を確認してください。")}</small>}
      {!once && trigger==="calendar" && !calendarEvent && <CalendarRuleEditor editor={legacyCalendar}/>}
      {calendarEvent && <div className="trigger-conditions">
        {eventAt!=="invitation" && <label><input type="checkbox" checked={acceptedOnly}
          onChange={event=>legacyCalendar.update({acceptedOnly:event.target.checked})}/>{translate("承諾した予定だけ")}</label>}
        {!!conditions.length && <small>{translate("すべての条件に合う予定だけが対象です。")}</small>}
        <TriggerConditions fields={calendarFields} conditions={conditions} defaultField="title" change={setConditions}/>
      </div>}
      <textarea autoFocus aria-label={promptLabel} placeholder={promptLabel} rows={7} required maxLength={32000}
        value={prompt} onChange={change=>setPrompt(change.target.value)}/>
      {once && agent && <small className="reminder-length" role={length>reminderLimit ? "alert" : undefined}>{length} / {reminderLimit}</small>}
      <div className="trigger-target">{botPicker}</div>
      {!agent && !calendarEvent && <small className="automation-route">{translate("チャットの既定モデルで毎回新しい個人チャットを開始します。")}</small>}
      {isolated && (once || home) && <small className="automation-route">{translate("移行した予定はホームチャットの履歴やメモリーを使いません。ホームで実行するには新しく作成してください。")}</small>}
      {!isolated && once && agent && <small>{translate(reminderDisclosure)}</small>}
      {!once && <>
        {calendarEnabled===false && !unassigned && (trigger==="calendar" || trigger==="preparation") &&
            <small role="status">{translate("保存後、設定でカレンダーを有効にすると予定の確認が始まります。")}</small>}
        {trigger==="preparation" && <small>{translate("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
        {!isolated && home && agent && !calendarEvent && <small className="automation-route">{translate("Bot のホームチャットで実行します。新着の確認には Slack または Gmail を選んでください。")}</small>}
        {agent && usesModel && state.failed && <small role="alert">{translate("自動実行の設定を読み込めませんでした。")}
            <button type="button" onClick={state.reload}>{translate("再試行")}</button></small>}
        {unassigned && <small>{translate("モデル未選択のため停止状態で保存します。モデルを選択し、オートメーションを保存し直してから再開してください。")}</small>}
        {calendarEvent ? <small className="automation-disclosure" role="status">{translate(eventAt==="invitation"
          ? "選択中のカレンダーで、初回の同期が完了した後に新たに見つかった未回答の招待ごとに実行します。今後7日間にかかる予定を同期のたびに比べるため、招待が届いた時刻ちょうどには実行しません。終日・不在の予定は除き、予定の名前と日時をモデルに送ります。"
          : "選択中のカレンダーの予定ごとに実行します。終日・不在・辞退した予定は除き、予定の名前と日時をモデルに送ります。")}</small>
          : scope && <small className="automation-disclosure" role="status">{scope}</small>}
        {isMeetingSignal(trigger) && <small>{translate("イベントに記録します。タスクを自動で始めたり、文字起こしや要約を添えたりしません。")}</small>}
        {existing && editedRun && <small>{translate("変更を保存すると、このオートメーションで待機中のタスクは中止されます。")}</small>}
      </>}
      <details className="automation-more"><summary>{translate("詳細設定")}</summary>
        <small>{translate("アプリ起動中、録音・文字起こしが終わってから実行します。")}</small>
      </details>
    </div>
  </EditorDialog>;
}
