import { describe, timing, unitySetting } from "./setting-values";
import { ArrowRight } from "@lucide/solid";
import { useDestinationLabel } from "../chat/review-destination";
import type { SettingsReview as Review, SettingValue } from "../../contract/setting-navigation";
import { language, translate } from "../language-core";
import "./settings-review.css";

export function SettingsReview({changes,reason}:Review) {
  const labelFor=useDestinationLabel();
  function display(id:string,value:SettingValue) {
    const choice=unitySetting(id,value);
    return choice ? labelFor(choice) : describe(id,value);
  }
  return <>
  {reason && <p class="setting-reason"><strong>{translate("AI が示した変更理由")}</strong><bdi>{reason}</bdi></p>}
  <dl class="setting-diff">{changes.map(({id,agent,label,before,after,applies})=><div>
    <dt>{agent && <bdi>{agent} · </bdi>}{label[language()]}<small>{translate(timing[applies])}</small></dt>
    <dd><bdi aria-label={translate("変更前")}>{display(id,before)}</bdi><ArrowRight aria-hidden="true"/>
      <bdi aria-label={translate("変更後")}>{display(id,after)}</bdi></dd>
    {after && id==="summary.fallbackModel" &&
      <dd class="fallback-notice"><small>{translate("要約できない場合に、同じ会議内容を代替モデルに一度だけ送ります。自動・一括要約にも適用します。")}</small></dd>}
  </div>)}</dl></>;
}
