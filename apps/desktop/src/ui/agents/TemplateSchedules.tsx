import type { ScheduleDraft } from "../../contract/tasks";
import { translate } from "../language";
import { scheduleLabel, sharingScope } from "./schedule-options";

export function TemplateSchedules({options, selected, change}: {
  options: ScheduleDraft[]; selected: ScheduleDraft[]; change: (items: ScheduleDraft[]) => void;
}) {
  return <section className="template-schedules">
    <b>{translate("一緒に追加する予定")}</b>
    <small>{translate("選んだ予定だけを追加します。Agent の自動実行を有効にするまで動きません。")}</small>
    {options.map((item, index) => <label key={index}>
      <input type="checkbox" checked={selected.includes(item)} onChange={event => change(event.target.checked
        ? [...selected, item] : selected.filter(current => current !== item))}/>
      <span><b>{scheduleLabel(item)}</b><span>{item.prompt}</span><small>{sharingScope(item.trigger)}</small>
        {item.trigger === "preparation" && <small>{translate("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
      </span>
    </label>)}
  </section>;
}
