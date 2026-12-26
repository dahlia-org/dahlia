import type { Harness } from "../contract/pi-launch";
import { resolveThinking, sameModel, type GenerationPlan } from "../contract/generation-models";
import { harnessName, RuntimeUnavailable, ModelFailure, ModelUnavailable, type AssistantProvider, type Completion, type Model, type ModelChoice, type ProviderRuntime, type Thinking } from "../contract/provider";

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
  const revisions=runtime.harnessRevisions;
  const used=new Set<Harness>();
  const models=new Map<string,ReturnType<Runtime["models"]>>();
  return async function generate<Result=never>(plan:GenerationPlan,{deadline,parse,...input}:Input & {
    deadline?:AbortSignal;parse?:(body:string)=>Result;
  },effort:Thinking=plan.primary.thinking ?? "medium") {
    const active=deadline ? AbortSignal.any([signal,deadline]) : signal;
    used.add(harnessName(plan.primary));
    function ensureActive() {
      active.throwIfAborted();
      if (revisions ? [...used].some(key=>runtime.harnessRevisions?.[key]!==revisions[key]) : runtime.accountRevision!==revision) throw new Error("接続が変更されました。もう一度実行してください。");
    }
    function beforeSend() {
      ensureActive();
      validate();
    }
    ensureActive();
    function catalogFor(choice:ModelChoice) {
      const required=`${choice.provider}/${choice.model}`;
      if (!models.has(required)) models.set(required,runtime.models(false,choice.provider,false,choice.model));
      return models.get(required)!;
    }
    async function attempt(choice:ModelChoice,catalog:Model[]) {
      beforeSend();
      if (!catalog.length) throw new RuntimeUnavailable("利用できるモデルがありません。設定でサインインしてください。");
      const selected = catalog.find(item=>sameModel(item,choice));
      if (!selected || (input.image || input.images?.length) && !selected.vision) {
        throw new ModelUnavailable("このモデルは利用できません。別のモデルを選択してください。");
      }
      const thinking = resolveThinking(selected.levels,effort);
      const model = {provider:choice.provider,model:choice.model,thinking};
      const body = await runtime.complete({...input,...model,beforeSend,background},active);
      ensureActive();
      if (!hasBody(body)) throw new ModelFailure("生成結果に本文がありません。もう一度実行してください。");
      return {body,model,result:parse?.(body),selected,requested:primary.find(item=>sameModel(item,plan.primary))};
    }
    const primary=await catalogFor(plan.primary);
    try { return await attempt(plan.primary,primary); }
    catch (error) {
      ensureActive();
      if (!(error instanceof ModelFailure) || !plan.fallback || sameModel(plan.primary,plan.fallback)) throw error;
      used.add(harnessName(plan.fallback));
      ensureActive();
      return attempt(plan.fallback,await catalogFor(plan.fallback));
    }
  };
}

export type GenerateContent = ReturnType<typeof generationModels>;
