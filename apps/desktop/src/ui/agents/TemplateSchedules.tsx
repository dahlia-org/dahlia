import type { ScheduleDraft } from "../../contract/tasks";
import { translate } from "../language";
import { scheduleLabel, sharingScope } from "./schedule-options";
import { conditionLabel } from "./TriggerConditions";

export function packageScheduleLabel(item:ScheduleDraft) {
  return [scheduleLabel(item),...(item.calendar?.conditions ?? []).map(conditionLabel)].join(" · ");
}

export function TemplateSchedules({options, selected, change}: {
  options: ScheduleDraft[]; selected: ScheduleDraft[]; change: (items: ScheduleDraft[]) => void;
}) {
  return <section className="template-schedules">
    <b>{translate("一緒に追加するオートメーション")}</b>
    <small>{translate("選んだオートメーションだけを追加します。Bot の自動実行を有効にするまで動きません。")}</small>
    {options.map((item, index) => <label key={index}>
      <input type="checkbox" checked={selected.includes(item)} onChange={event => change(event.target.checked
        ? [...selected, item] : selected.filter(current => current !== item))}/>
      <span><b>{packageScheduleLabel(item)}</b><span>{item.prompt}</span><small>{sharingScope(item.trigger,item.calendar)}</small>
        {item.trigger === "preparation" && <small>{translate("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
      </span>
    </label>)}
  </section>;
}
