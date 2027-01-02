export const setupSteps = ["recording", "permissions", "providers", "calendar", "review"] as const;
export type SetupStep = typeof setupSteps[number];
export type Marker = SetupStep | "done";

export function setupStep(value: string | null): Marker | undefined {
  return value === "done" ? value : setupSteps.find(step => step === value);
}

export const steps = {
  recording: { label: "録音と言語", title: "どんな会話を録音しますか？", detail: "対面ならマイクだけ、オンライン会議なら Mac の音声も選びます。文字起こしはこの Mac で行います。" },
  permissions: { label: "アクセス権", title: "録音に必要なアクセス権", detail: "使う機能だけ許可してください。メモは許可なしで始められます。" },
  providers: { label: "AI と接続", title: "要約やチャットを使う", detail: "任意です。AI を使うと、必要な会議の内容を選んだモデルに送信します。録音や文字起こしに AI の接続は不要です。" },
  calendar: { label: "カレンダー", title: "予定から会議を始める", detail: "任意です。使う予定表を選ぶとダッシュボードに予定が並びます。予定を表示するだけでは録音は始まりません。" },
  review: { label: "設定の確認", title: "設定を確認しましょう", detail: "項目を選ぶと見直せます。あとから「設定」でも変更できます。" },
} as const;
