import { ArrowRight } from "lucide-react";
import { readingWidths } from "../../contract/appearance";
import { agentLanguageCodes } from "../../contract/agent-language";
import { summaryStyles } from "../../contract/ai-preferences";
import { intensity } from "../reasoning";
import { useDestinationLabel } from "../model-catalog";
import { FallbackNotice } from "../FallbackNotice";
import type { SettingsReview as Review, SettingTiming, SettingValue } from "../../contract/setting-navigation";
import { language, translate, type Message } from "../language";
import "./settings-review.css";

const timing = {
  now:"保存後すぐに反映", generation:"次の生成から", agent:"Bot の次の応答から", recording:"次の録音から", chat:"次の回答から",
  automation:"次に追加・再試行する自動タスクから",
  intake:"新しい取り込み元の初期値。既存の送信先は変わりません",
  "next-recording-transcription-generation-or-batch":"録音・文字起こし・手動生成（再生成を含む）・一括生成の開始前にオンにしてください。オフにすると送信待ちの処理は取り消され、オンに戻しても開始済みの処理には適用されません。",
  "manual-now-automatic-next-recording":"手動撮影と切り抜きにはすぐ、自動撮影には次の録音から",
} as const satisfies Record<SettingTiming,Message>;

const names = new Map<string,Message>(Object.entries({
  system:"システムに従う",light:"ライト",dark:"ダーク",...readingWidths,...summaryStyles,...intensity,concise:"簡潔",
} as const));
const languageCodes:Record<string,string> = agentLanguageCodes;

function describe(id:string,value:SettingValue) {
  if (typeof value==="boolean") return value ? translate("オン") : translate("オフ");
  if (id==="appearance.textSize") return `${value} pt`;
  if ((id==="agent.language" || id==="summary.reasoningEffort" || id==="agent.unattendedEffort" || id==="agent.intakeEffort") && value==="") return translate("自動");
  if (id==="agent.intakeModel" && value==="") return translate("取り込み元ごとに選択");
  if (id==="summary.fallbackModel" && value==="") return translate("使わない");
  if (id==="agents.autoReviewModel" && value==="") return translate("使わない（毎回手動で確認）");
  if (value==="") return id==="summary.model" || id==="agent.unattendedModel" ? translate("未選択") : translate("未設定");
  if (typeof value!=="string") return String(value);
  if (id.startsWith("meetingLinks.")) {
    if (value==="inherit") return translate("共通のブラウザを使う");
    if (value==="system") return translate("macOS の既定");
    return value.slice("application:".length);
  }
  const label = names.get(value);
  if (label) return translate(label);
  if (id==="agent.language" || id==="appearance.language" || id==="workspace.outputLanguage") {
    return new Intl.DisplayNames(language(),{type:"language"}).of(languageCodes[value] ?? value) ?? value;
  }
  return value;
}

export function unitySetting(id:string,value:SettingValue) {
  if (id.toLowerCase().endsWith("model") && typeof value==="string" && value.startsWith("Pi/unity-"))
    return {provider:"Pi",model:value.slice(3)};
}

export function SettingsReview({changes,reason}:Review) {
  const labelFor=useDestinationLabel();
  function display(id:string,value:SettingValue) {
    const choice=unitySetting(id,value);
    return choice ? labelFor(choice) : describe(id,value);
  }
  return <>
  {reason && <p className="setting-reason"><strong>{translate("AI が示した変更理由")}</strong><bdi>{reason}</bdi></p>}
  <dl className="setting-diff">{changes.map(({id,agent,label,before,after,applies},index)=><div key={`${id}:${index}`}>
    <dt>{agent && <bdi>{agent} · </bdi>}{label[language()]}<small>{translate(timing[applies])}</small></dt>
    <dd><bdi aria-label={translate("変更前")}>{display(id,before)}</bdi><ArrowRight aria-hidden="true"/>
      <bdi aria-label={translate("変更後")}>{display(id,after)}</bdi></dd>
    {after && id==="summary.fallbackModel" &&
      <dd className="fallback-notice"><FallbackNotice/></dd>}
  </div>)}</dl></>;
}
