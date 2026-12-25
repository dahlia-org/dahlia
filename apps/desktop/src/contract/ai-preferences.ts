import { validateGenerationModels, type ChatDefaults, type ImageModels, type SummaryModels } from "./generation-models";
import { thinkingLevels } from "./provider";
import { isGateway } from "./gateway";

export const summaryStyles = {
  brief: "簡潔", standard: "標準", detailed: "詳細", eventSummary: "講演・セッション", eventTimeline: "イベント時系列",
} as const;
export type SummaryStyle = keyof typeof summaryStyles;
export type FollowUpMode = "queue" | "steer";
export type MemoryPreferences = {memoryReview:boolean};

export function allowsMemoryReview(settings:MemoryPreferences) {
  return settings.memoryReview;
}

export type SummaryAutomation = ImageModels & {autoSummary: boolean; summaryImages: boolean};
export type AIPreferences = SummaryAutomation & SummaryModels & ChatDefaults & MemoryPreferences & {
  analyzeCaptures: boolean;
  instructions: string; summaryPrompt: string; language: string;
  profile: string; profilePath: string; applyToSummary: boolean; detail: SummaryStyle;
  dreamProvider: string; dreamModel: string;
  taskProvider: string; taskModel: string;
  reviewProvider: string; reviewModel: string; triageHost: string;
  dreamThinking: "low" | "medium"; followUp: FollowUpMode; continueAfterRestart:boolean;
};

export const defaultAI: AIPreferences = {
  memoryReview:true,
  provider: "", model: "", chatThinking: "", dreamProvider: "", dreamModel: "", instructions: "", language: "日本語", autoSummary: false,
  taskProvider:"", taskModel:"", dreamThinking: "medium", reviewProvider:"", reviewModel:"", triageHost:"", followUp: "queue", continueAfterRestart:true,
  profile: "", profilePath: "", applyToSummary: false, detail: "standard",
  summaryProvider: "", summaryModel: "", imageProvider: "", imageModel: "", summaryImages: false, analyzeCaptures: false,
  summaryThinking: "", summaryFallbackProvider: "", summaryFallbackModel: "", imageFallbackProvider: "", imageFallbackModel: "",
  summaryPrompt: "会議の要点、決定事項、未決事項、次のアクションを Markdown で整理してください。根拠のない内容は補わず、担当者や期限が不明なら明記してください。",
};

export function validateSummaryStyle(style: SummaryStyle) {
  if (typeof style !== "string" || !Object.hasOwn(summaryStyles, style)) throw new Error("要約スタイルを選択してください。");
}

export function validateAI(input: AIPreferences) {
  validateSummaryStyle(input.detail);
  if (input.chatThinking!=="" && (!input.model || !thinkingLevels.includes(input.chatThinking))) throw new Error("このモデルの推論強度を選び直してください。");
  if (input.triageHost!=="" && !isGateway(input.triageHost)) throw new Error("事前審査の接続先を確認してください。");
  if (input.followUp!=="queue" && input.followUp!=="steer") throw new Error("実行中の追加送信の方式を選択してください。");
  if (!["medium", "low"].includes(input.dreamThinking)) throw new Error("メモリーの推論強度を確認してください。");
  if (!input.language.trim()) throw new Error("回答言語を確認してください。");
  if (!input.summaryPrompt.trim()) throw new Error("要約の設定を確認してください。");
  if (input.summaryImages && !input.imageModel) throw new Error("要約用の画像認識モデルを選択してください。");
  if (input.analyzeCaptures && !input.imageModel) throw new Error("画像に対応したモデルを選択してください。");
  validateGenerationModels(input);
  if (!!input.taskProvider !== !!input.taskModel || !!input.dreamProvider !== !!input.dreamModel || !!input.provider !== !!input.model || !!input.reviewProvider !== !!input.reviewModel) throw new Error("モデルを選択してください。");
}
