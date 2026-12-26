import type { AIPreferences } from "../contract/ai-preferences";
import { samePlan, summaryPlan, withSummaryModel } from "../contract/generation-models";
import type { SummarySource } from "../contract/library";
import type { SummaryImageSelection } from "../contract/summary-images";
import type { AssistantProvider, Model, ModelChoice, ProviderRuntime } from "../contract/provider";
import type { Media } from "../platform/media";
import type { Store } from "../storage/store";
import type { generationContext } from "./generation-context";
import { generationModels } from "./generation-models";
import { summaryImages } from "./summary-images";

type SummaryJob = {
  store: Pick<Store,"documents"|"library"|"preferences"|"imageBytes"|"shots">; id:string; base:string | null; settings:AIPreferences; model?:ModelChoice; signal:AbortSignal;
  runtime:AssistantProvider & Pick<ProviderRuntime,"models">; media:Pick<Media,"preview">;
  context:ReturnType<typeof generationContext>; source:SummarySource; selection?:SummaryImageSelection; background?:boolean;
  progress?: (stage:"images" | "writing") => void;
};

function provenance(choice:ModelChoice,entry?:Model) {
  return entry?.workspace && entry.service ? {...choice,provider:`Dahlia / ${entry.workspace}`,model:entry.service} : choice;
}

export function summaryGeneration({store,id,base,settings,model,signal,runtime,media,context,source,selection,background,progress}:SummaryJob) {
  const plan = summaryPlan(settings);
  const images = settings.summaryImages || selection!==undefined ? summaryImages(store,id,settings,signal,runtime.accountRevision,selection,model) : undefined;
  const generate = generationModels(runtime,signal,()=>{
    const current = withSummaryModel(store.preferences.read(),model);
    if (!samePlan(plan,summaryPlan(current))) throw new Error("要約モデルの設定が変わりました。もう一度要約してください。");
    images?.validate();
    context.validateSummary();
  },background);
  return async (profile:string)=>{
    if (images?.count) progress?.("images");
    const analysis = await images?.describe(generate,media);
    const {system,prompt} = context.completion(profile,analysis?.descriptions);
    progress?.("writing");
    const {body,model,selected,requested} = await generate(plan,{system,prompt});
    signal.throwIfAborted();
    images?.validate();
    if (store.library.metadata(id).trashed) throw new Error("会議はゴミ箱にあります。");
    const executed=provenance(model,selected);
    return store.documents.save({id,kind:"summary",body,base},executed.model,{
      ...source,...executed,requested:provenance(plan.primary,requested),images:analysis?.coverage,
    }).current!;
  };
}
