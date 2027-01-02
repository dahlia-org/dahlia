import type { Message } from "../language-core";
import type { SummaryStyle } from "../../contract/ai-preferences";

export const summaryStyleDescriptions: Record<SummaryStyle, Message> = {
  brief: "結論と次のアクションを短い箇条書きにします。",
  standard: "話題ごとに要点と決定事項、次のアクションを整理します。",
  detailed: "議論の背景や選択肢、未決事項、担当者、期限まで整理します。",
  eventSummary: "講演の流れに沿って、主張とその根拠、デモや具体例、学びをまとめます。",
  eventTimeline: "解説の展開、デモの手順と結果、質疑応答を時系列でたどります。",
};
