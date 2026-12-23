import { thinkingLevels, type Model, type ModelChoice, type ProviderRuntime } from "../contract/provider";

export async function chatModel(runtime:Pick<ProviderRuntime,"models">, choice:ModelChoice, needsVision=false,signal?:AbortSignal):Promise<ModelChoice> {
  if (!signal) return requireModel(await runtime.models(false,choice.provider),choice,needsVision);
  signal.throwIfAborted();
  const cancelled=Promise.withResolvers<never>();
  const cancel=()=>cancelled.reject(signal.reason);
  signal.addEventListener("abort",cancel,{once:true});
  try {
    const catalog=await Promise.race([runtime.models(false,choice.provider),cancelled.promise]);
    return requireModel(catalog,choice,needsVision);
  } finally { signal.removeEventListener("abort",cancel); }
}

export function requireModel(catalog:Model[],choice:ModelChoice,needsVision=false):ModelChoice {
  const item = catalog.find(model=>model.provider===choice.provider && model.model===choice.model);
  if (!item) throw new Error("このモデルは利用できません。別のモデルを選択してください。");
  if (needsVision && !item.vision) throw new Error("画像に対応したモデルを選択するか、画像を外してください。");
  const {thinking} = choice;
  if (thinking!==undefined && (!thinkingLevels.includes(thinking) || !item.levels?.includes(thinking))) {
    throw new Error("このモデルの推論強度を選び直してください。");
  }
  return {provider:item.provider,model:item.model,thinking};
}
