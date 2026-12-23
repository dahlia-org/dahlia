import { resolveThinking, sameModel, type GenerationPlan } from "../contract/generation-models";
import { ModelFailure, ModelUnavailable, type AssistantProvider, type Completion, type ModelChoice, type ProviderRuntime, type Thinking } from "../contract/provider";

type Runtime = AssistantProvider & Pick<ProviderRuntime,"models">;
type Input = Pick<Completion,"prompt"|"system"|"image"|"images">;

function hasBody(body:string) {
  return body.split(/\r?\n/).some(line=>{
    if (/^\s*(?:#{1,6}\s|\[[^\]]+\]:|<https?:\/\/)/.test(line)) return false;
    const text = line.replace(/!?\[[^\]]*\]\([^)]*\)|https?:\/\/\S+|<[^>]*>/g, "");
    return /[\p{L}\p{N}]/u.test(text);
  });
}

export function generationModels(runtime:Runtime, signal:AbortSignal, validate:()=>void,background=false) {
  const revision = runtime.accountRevision;
  let models:ReturnType<Runtime["models"]> | undefined;
  return async function generate<Result=never>(plan:GenerationPlan,{deadline,parse,...input}:Input & {
    deadline?:AbortSignal;parse?:(body:string)=>Result;
  },effort:Thinking=plan.primary.thinking ?? "medium") {
    const active=deadline ? AbortSignal.any([signal,deadline]) : signal;
    function ensureActive() {
      active.throwIfAborted();
      if (runtime.accountRevision!==revision) throw new Error("接続が変更されました。もう一度実行してください。");
    }
    function beforeSend() {
      ensureActive();
      validate();
    }
    ensureActive();
    const catalog = await (models ??= runtime.models());
    ensureActive();
    if (!catalog.length) throw new ModelUnavailable("利用できるモデルがありません。設定でサインインしてください。");
    async function attempt(choice:ModelChoice) {
      beforeSend();
      const selected = catalog.find(item=>sameModel(item,choice));
      if (!selected || (input.image || input.images?.length) && !selected.vision) {
        throw new ModelUnavailable("このモデルは利用できません。別のモデルを選択してください。");
      }
      const thinking = resolveThinking(selected.levels,effort);
      const model = {provider:choice.provider,model:choice.model,thinking};
      const body = await runtime.complete({...input,...model,beforeSend,background},active);
      ensureActive();
      if (!hasBody(body)) throw new ModelFailure("生成結果に本文がありません。もう一度実行してください。");
      return {body,model,result:parse?.(body)};
    }
    try { return await attempt(plan.primary); }
    catch (error) {
      ensureActive();
      if (!(error instanceof ModelFailure) || !plan.fallback || sameModel(plan.primary,plan.fallback)) throw error;
      return attempt(plan.fallback);
    }
  };
}

export type GenerateContent = ReturnType<typeof generationModels>;
