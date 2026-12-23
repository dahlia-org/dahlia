import { translate, type Message } from "./language";
import { summaryStyles, type SummaryStyle } from "../contract/ai-preferences";

const descriptions: Record<SummaryStyle, Message> = {
  brief: "結論と次のアクションを短い箇条書きにします。",
  standard: "話題ごとに要点と決定事項、次のアクションを整理します。",
  detailed: "議論の背景や選択肢、未決事項、担当者、期限まで整理します。",
  eventSummary: "講演の流れに沿って、主張とその根拠、デモや具体例、学びをまとめます。",
  eventTimeline: "解説の展開、デモの手順と結果、質疑応答を時系列でたどります。",
};

type StyleSelectProps = {
  value: SummaryStyle | "";
  change: (value: SummaryStyle | "") => void;
  defaultStyle?: SummaryStyle;
};

export function SummaryStyleSelect({value, change, defaultStyle}: StyleSelectProps) {
  const selected = value || defaultStyle;
  return <select aria-label={translate("要約スタイル")} value={value} aria-description={selected && translate(descriptions[selected])}
    onChange={event => change(event.target.value as SummaryStyle | "")}>
    {defaultStyle && <option value="">{translate(summaryStyles[defaultStyle])}{translate("（既定）")}</option>}
    {Object.entries(summaryStyles).map(([key, label]) => <option key={key} value={key}>{translate(label)}</option>)}
  </select>;
}

export function DefaultSummaryStyle({value, change}: {value: SummaryStyle; change: (style: SummaryStyle) => void}) {
  return <div>
    <label data-setting="summary.style">{translate("要約スタイル")}<SummaryStyleSelect value={value} change={style => style && change(style)}/></label>
    <small>{translate(descriptions[value])}</small>
  </div>;
}
