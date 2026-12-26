import { waitForModels, thinkingLevels, type Model, type ModelChoice, type ProviderRuntime } from "../contract/provider";

export async function chatModel(runtime:Pick<ProviderRuntime,"models">, choice:ModelChoice, needsVision=false,signal?:AbortSignal):Promise<ModelChoice> {
  const load=()=>runtime.models(false,choice.provider,false,choice.model);
  return requireModel(await (signal ? waitForModels(signal,load) : load()),choice,needsVision);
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
