import { validateGenerationModels, type ChatDefaults, type ImageModels, type SummaryModels } from "./generation-models";
import { normalizeDestination } from "./intake";
import { harnessName, thinkingLevels, type Thinking, type ModelChoice } from "./provider";
import { isGateway } from "./gateway";

export const summaryStyles = {
  brief: "簡潔", standard: "標準", detailed: "詳細", eventSummary: "講演・セッション", eventTimeline: "イベント時系列",
} as const;
export type SummaryStyle = keyof typeof summaryStyles;
export type FollowUpMode = "queue" | "steer";

type SummarySettings = ImageModels & {autoSummary: boolean; summaryDriveEmail:string; summaryImages: boolean};
export type SummaryAutomation = SummarySettings & {driveRevision:number};
export type AIPreferences = SummarySettings & SummaryModels & ChatDefaults & {
  analyzeCaptures: boolean;
  instructions: string; summaryPrompt: string; language: string;
  profile: string; profilePath: string; applyToSummary: boolean; detail: SummaryStyle;
  intakeProvider:string; intakeModel:string; intakeThinking:Thinking|"";
  taskProvider: string; taskModel: string;
  reviewProvider: string; reviewModel: string; triageHost: string;
  followUp: FollowUpMode; continueAfterRestart:boolean;
};

export const defaultAI: AIPreferences = {
  provider: "", model: "", chatThinking: "", instructions: "", language: "日本語", autoSummary: false, summaryDriveEmail:"",
  intakeProvider:"", intakeModel:"", intakeThinking:"",
  taskProvider:"", taskModel:"", reviewProvider:"", reviewModel:"", triageHost:"", followUp: "queue", continueAfterRestart:true,
  profile: "", profilePath: "", applyToSummary: false, detail: "standard",
  summaryProvider: "", summaryModel: "", imageProvider: "", imageModel: "", summaryImages: false, analyzeCaptures: false,
  summaryThinking: "", summaryFallbackProvider: "", summaryFallbackModel: "", imageFallbackProvider: "", imageFallbackModel: "",
  summaryPrompt: "会議の要点、決定事項、未決事項、次のアクションを Markdown で整理してください。根拠のない内容は補わず、担当者や期限が不明なら明記してください。",
};

export function validateSummaryStyle(style: SummaryStyle) {
  if (typeof style !== "string" || !Object.hasOwn(summaryStyles, style)) throw new Error("要約スタイルを選択してください。");
}

export function intakeChoice({intakeProvider:provider,intakeModel:model,intakeThinking:thinking}:Pick<AIPreferences,"intakeProvider"|"intakeModel"|"intakeThinking">):ModelChoice|null {
  if (provider==="" && model==="" && thinking==="") return null;
  const choice=normalizeDestination({provider,model,thinking:thinking==="" ? undefined : thinking});
  if (harnessName(choice)!=="Pi") throw new Error("取り込みには Pi を選択してください。");
  return choice;
}

export function validateAI(input: AIPreferences) {
  intakeChoice(input);
  validateSummaryStyle(input.detail);
  if (input.summaryDriveEmail && !/^[^\s@]+@[^\s@]+$/.test(input.summaryDriveEmail)) throw new Error("Google アカウントを確認してください。");
  if (input.chatThinking!=="" && (!input.model || !thinkingLevels.includes(input.chatThinking))) throw new Error("このモデルの推論強度を選び直してください。");
  if (input.triageHost!=="" && !isGateway(input.triageHost)) throw new Error("事前審査の接続先を確認してください。");
  if (input.followUp!=="queue" && input.followUp!=="steer") throw new Error("実行中の追加送信の方式を選択してください。");
  if (!input.language.trim()) throw new Error("回答言語を確認してください。");
  if (!input.summaryPrompt.trim()) throw new Error("要約の設定を確認してください。");
  if (input.summaryImages && !input.imageModel) throw new Error("要約用の画像認識モデルを選択してください。");
  if (input.analyzeCaptures && !input.imageModel) throw new Error("画像に対応したモデルを選択してください。");
  validateGenerationModels(input);
  if (!!input.taskProvider !== !!input.taskModel || !!input.provider !== !!input.model || !!input.reviewProvider !== !!input.reviewModel) throw new Error("モデルを選択してください。");
}
