import { useState } from "react";
import type { CalendarRule } from "../../contract/calendar-signals";
import { weekdays } from "../../contract/tasks";
import { translate } from "../language";
import { triggers } from "./schedule-options";
import "./calendar-rule.css";

function initialTiming(rule?:CalendarRule) {
  return {
    daily:!rule || !!rule.dailyAt, dailyAt:rule?.dailyAt ?? "08:00",
    weekly:!!rule?.weeklyAt, weekday:rule?.weekday ?? 2, weeklyAt:rule?.weeklyAt ?? "08:00",
    before:!!rule?.leadHours, lead:String(rule?.leadHours ?? 1), acceptedOnly:rule?.acceptedOnly ?? false,
  };
}

export function useCalendarRule(rule?:CalendarRule) {
  const [timing,setTiming]=useState(()=>initialTiming(rule));
  const {daily,dailyAt,weekly,weekday,weeklyAt,before,lead,acceptedOnly}=timing;
  const selected = daily || weekly || before;
  const invalidLead = before && !(Number(lead)>0 && Number(lead)<168);
  const valid = selected && (!daily || !!dailyAt) && (!weekly || !!weeklyAt) && !invalidLead;
  const value:CalendarRule = {dailyAt:daily ? dailyAt : undefined,weeklyAt:weekly ? weeklyAt : undefined,
    weekday:weekly ? weekday : undefined,leadHours:before ? Number(lead) : undefined,acceptedOnly};
  const changed = !rule || value.dailyAt!==rule.dailyAt || value.weeklyAt!==rule.weeklyAt || value.weekday!==rule.weekday ||
    value.leadHours!==rule.leadHours || value.acceptedOnly!==rule.acceptedOnly;
  function update(edit:Partial<typeof timing>) { setTiming(current=>({...current,...edit})); }
  return {timing,value,changed,selected,valid,invalidLead,update};
}

export function CalendarRuleEditor({editor,resetConsent}:{editor:ReturnType<typeof useCalendarRule>;resetConsent:()=>void}) {
  const {timing,valid,selected}=editor;
  function update(edit:Partial<typeof timing>) {
    resetConsent();
    editor.update(edit);
  }
  return <section className="calendar-rule" aria-label={translate("カレンダーの通知")}>
    <div>
      <label><input type="checkbox" checked={timing.daily} onChange={event=>update({daily:event.target.checked})}/>{translate("今日の残りの予定")}</label>
      {timing.daily && <input type="time" required aria-label={translate("毎日の通知時刻")} value={timing.dailyAt} onChange={event=>update({dailyAt:event.target.value})}/>}
    </div>
    <div>
      <label><input type="checkbox" checked={timing.weekly} onChange={event=>update({weekly:event.target.checked})}/>{translate("今後7日間の予定")}</label>
      {timing.weekly && <span>
        <select aria-label={translate("週の通知曜日")} value={timing.weekday} onChange={event=>update({weekday:Number(event.target.value)})}>
          {weekdays.map((day,index)=><option key={day} value={index+1}>{translate(triggers[day])}</option>)}
        </select>
        <input type="time" required aria-label={translate("週の通知時刻")} value={timing.weeklyAt} onChange={event=>update({weeklyAt:event.target.value})}/>
      </span>}
    </div>
    <div>
      <label><input type="checkbox" checked={timing.before} onChange={event=>update({before:event.target.checked})}/>{translate("会議の前")}</label>
      {timing.before && <span><input type="number" required min="0" max="168" step="any" aria-invalid={editor.invalidLead} aria-label={translate("会議の何時間前")}
        value={timing.lead} onChange={event=>update({lead:event.target.value})}/>{translate("時間前")}</span>}
    </div>
    {!valid && <small role="alert">{!selected ? translate("通知を1つ以上選んでください。") : editor.invalidLead
      ? translate("0より大きく168未満の時間を入力してください。30分前は 0.5 です。") : translate("カレンダーの通知条件を確認してください。")}</small>}
    <div>
      <label><input type="checkbox" checked={timing.acceptedOnly} onChange={event=>update({acceptedOnly:event.target.checked})}/>{translate("承諾した予定だけ")}</label>
      {timing.acceptedOnly && <small>{translate("主催する予定と出席者のいない予定も含みます。")}</small>}
    </div>
    <small>{translate("選択中のカレンダーから辞退した予定を除きます。終日予定は一覧だけに含みます。")}</small>
  </section>;
}
