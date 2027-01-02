import { createSignal } from "solid-js";
import type { CalendarRule } from "../../contract/calendar-signals";
import { weekdays } from "../../contract/tasks";
import { translate } from "../language-core";
import { triggers } from "./schedule-options";
import "./calendar-rule.css";

function initialTiming(rule?:CalendarRule) {
  return {
    daily:!rule || !!rule.dailyAt, dailyAt:rule?.dailyAt ?? "08:00",
    weekly:!!rule?.weeklyAt, weekday:rule?.weekday ?? 2, weeklyAt:rule?.weeklyAt ?? "08:00",
    before:!!rule?.leadHours, lead:String(rule?.leadHours ?? 1), acceptedOnly:rule?.acceptedOnly ?? false,
  };
}

export function createCalendarRuleEditor(rule?:CalendarRule) {
  const [timing,setTiming]=createSignal(initialTiming(rule));
  function read() {
    const {daily,dailyAt,weekly,weekday,weeklyAt,before,lead,acceptedOnly}=timing();
    const selected = daily || weekly || before;
    const invalidLead = before && !(Number(lead)>0 && Number(lead)<168);
    const valid = selected && (!daily || !!dailyAt) && (!weekly || !!weeklyAt) && !invalidLead;
    const value:CalendarRule = {dailyAt:daily ? dailyAt : undefined,weeklyAt:weekly ? weeklyAt : undefined,
      weekday:weekly ? weekday : undefined,leadHours:before ? Number(lead) : undefined,acceptedOnly};
    const changed = !rule || value.dailyAt!==rule.dailyAt || value.weeklyAt!==rule.weeklyAt || value.weekday!==rule.weekday ||
      value.leadHours!==rule.leadHours || value.acceptedOnly!==rule.acceptedOnly;
    return {value,changed,selected,valid,invalidLead};
  }
  function update(edit:Partial<ReturnType<typeof timing>>) { setTiming(current=>({...current,...edit})); }
  return {timing,read,update};
}

export function CalendarRuleEditor({editor}:{editor:ReturnType<typeof createCalendarRuleEditor>}) {
  const {timing,read,update}=editor;
  return <section class="calendar-rule" aria-label={translate("カレンダーの通知")}>
    <div>
      <label><input type="checkbox" checked={timing().daily} onInput={event=>update({daily:event.currentTarget.checked})}/>{translate("今日の残りの予定")}</label>
      {timing().daily && <input type="time" required aria-label={translate("毎日の通知時刻")} value={timing().dailyAt} onInput={event=>update({dailyAt:event.currentTarget.value})}/>}
    </div>
    <div>
      <label><input type="checkbox" checked={timing().weekly} onInput={event=>update({weekly:event.currentTarget.checked})}/>{translate("今後7日間の予定")}</label>
      {timing().weekly && <span>
        <select aria-label={translate("週の通知曜日")} value={timing().weekday} onChange={event=>update({weekday:Number(event.currentTarget.value)})}>
          {weekdays.map((day,index)=><option value={index+1}>{translate(triggers[day])}</option>)}
        </select>
        <input type="time" required aria-label={translate("週の通知時刻")} value={timing().weeklyAt} onInput={event=>update({weeklyAt:event.currentTarget.value})}/>
      </span>}
    </div>
    <div>
      <label><input type="checkbox" checked={timing().before} onInput={event=>update({before:event.currentTarget.checked})}/>{translate("会議の前")}</label>
      {timing().before && <span><input type="number" required min="0" max="168" step="any" aria-invalid={read().invalidLead ? "true":"false"} aria-label={translate("会議の何時間前")}
        value={timing().lead} onInput={event=>update({lead:event.currentTarget.value})}/>{translate("時間前")}</span>}
    </div>
    {!read().valid && <small role="alert">{!read().selected ? translate("通知を1つ以上選んでください。") : read().invalidLead
      ? translate("0より大きく168未満の時間を入力してください。30分前は 0.5 です。") : translate("カレンダーの通知条件を確認してください。")}</small>}
    <div>
      <label><input type="checkbox" checked={timing().acceptedOnly} onInput={event=>update({acceptedOnly:event.currentTarget.checked})}/>{translate("承諾した予定だけ")}</label>
      {timing().acceptedOnly && <small>{translate("主催する予定と出席者のいない予定も含みます。")}</small>}
    </div>
    <small>{translate("選択中のカレンダーから辞退した予定を除きます。終日予定は一覧だけに含みます。")}</small>
  </section>;
}
