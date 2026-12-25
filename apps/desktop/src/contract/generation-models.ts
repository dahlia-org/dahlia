import { thinkingLevels, type Model, type ModelChoice, type Thinking } from "./provider";

export type ChatDefaults = {provider:string; model:string; chatThinking:Thinking | ""};

export function defaultModel({provider,model}:Pick<ChatDefaults,"provider"|"model">):ModelChoice {
  return {provider,model};
}

export function defaultChatModel(settings:ChatDefaults):ModelChoice {
  const choice=defaultModel(settings);
  return settings.chatThinking ? {...choice,thinking:settings.chatThinking} : choice;
}

export type ImageModels = {
  imageProvider:string; imageModel:string; imageFallbackProvider:string; imageFallbackModel:string;
};
export type SummaryModels = {
  provider:string; model:string; summaryProvider:string; summaryModel:string; summaryThinking:Thinking | "";
  summaryFallbackProvider:string; summaryFallbackModel:string;
};
export type GenerationPlan = {primary:ModelChoice; fallback?:ModelChoice};
export type GenerationKind = "summary" | "image";

export function sameModel(left:ModelChoice | undefined, right:ModelChoice | undefined) {
  return left?.provider===right?.provider && left?.model===right?.model;
}

export function samePlan(left:GenerationPlan, right:GenerationPlan) {
  return sameModel(left.primary,right.primary) && left.primary.thinking===right.primary.thinking && sameModel(left.fallback,right.fallback);
}

export function summaryPlan(settings:SummaryModels):GenerationPlan {
  const {provider,model,summaryProvider,summaryModel,summaryThinking,summaryFallbackProvider,summaryFallbackModel} = settings;
  return {
    primary:{provider:summaryModel ? summaryProvider : provider,model:summaryModel || model,thinking:summaryThinking || undefined},
    fallback:summaryFallbackModel ? {provider:summaryFallbackProvider,model:summaryFallbackModel} : undefined,
  };
}

export function withSummaryModel<T extends SummaryModels>(settings:T, choice?:ModelChoice):T {
  if (!choice) return settings;
  const fallback=sameModel(choice,{provider:settings.summaryFallbackProvider,model:settings.summaryFallbackModel});
  return {...settings,summaryProvider:choice.provider,summaryModel:choice.model,summaryThinking:choice.thinking ?? "",
    ...fallback && {summaryFallbackProvider:"",summaryFallbackModel:""}};
}

export function validSummaryChoice(choice:unknown):choice is ModelChoice {
  if (!choice || typeof choice!=="object") return false;
  const {provider,model,thinking}=choice as Record<string,unknown>;
  return typeof provider==="string" && !!provider && typeof model==="string" && !!model &&
    (thinking===undefined || thinkingLevels.includes(thinking as Thinking));
}

export function imagePlan(settings:ImageModels):GenerationPlan {
  const {imageProvider,imageModel,imageFallbackProvider,imageFallbackModel} = settings;
  return {
    primary:{provider:imageProvider,model:imageModel},
    fallback:imageFallbackModel ? {provider:imageFallbackProvider,model:imageFallbackModel} : undefined,
  };
}

export function validateGenerationModels(settings:SummaryModels & ImageModels) {
  if (settings.summaryThinking!=="" && !thinkingLevels.includes(settings.summaryThinking)) throw new Error("要約の推論強度を確認してください。");
  for (const kind of ["summary","image","summaryFallback","imageFallback"] as const) {
    if (!!settings[`${kind}Model`]!==!!settings[`${kind}Provider`]) throw new Error("モデルを選択してください。");
  }
  for (const {primary,fallback} of [summaryPlan(settings),imagePlan(settings)]) {
    if (!primary.model && (fallback || primary.thinking)) throw new Error("先に通常モデルを選択してください。");
    if (sameModel(primary,fallback)) throw new Error("代替モデルには通常モデルと異なるモデルを選択してください。");
  }
}

export function validateModelChange(kind:GenerationKind, before:GenerationPlan, after:GenerationPlan, catalog:Model[]) {
  function requireModel(choice:ModelChoice) {
    const selected = catalog.find(item=>sameModel(item,choice));
    if (kind==="image" && !selected?.vision) throw new Error("画像に対応したモデルを選択してください。");
    if (!selected) throw new Error("このモデルは利用できません。別のモデルを選択してください。");
    if (choice.thinking && !selected.levels?.includes(choice.thinking)) throw new Error("このモデルの推論強度を選び直してください。");
  }
  const changed = !sameModel(before.primary,after.primary);
  if (after.primary.model && (changed || after.primary.thinking && before.primary.thinking!==after.primary.thinking)) requireModel(after.primary);
  if (after.fallback && (changed || !sameModel(before.fallback,after.fallback))) requireModel(after.fallback);
}

export function resolveThinking(levels:Thinking[] | undefined, requested:Thinking):Thinking | undefined {
  if (!levels?.length) return;
  const supported = thinkingLevels.filter(level=>levels.includes(level));
  return supported.findLast(level=>thinkingLevels.indexOf(level)<=thinkingLevels.indexOf(requested)) ?? supported[0];
}
