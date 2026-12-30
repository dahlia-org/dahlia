import type { Preferences } from "./preferences";
import { imagePlan, sameModel, summaryPlan } from "./generation-models";

export function updateModelPreferences(previous:Preferences, patch:Partial<Preferences>):Preferences {
  const next = {...previous,...patch};
  if (patch.intakeThinking===undefined && (previous.intakeProvider!==next.intakeProvider || previous.intakeModel!==next.intakeModel)) next.intakeThinking="";
  if (!sameModel(previous,next)) next.chatThinking = "";
  if (!sameModel(summaryPlan(previous).primary,summaryPlan(next).primary)) {
    next.summaryThinking = "";
    next.summaryFallbackProvider = next.summaryFallbackModel = "";
    if (!summaryPlan(next).primary.model) next.autoSummary = false;
  }
  const before = imagePlan(previous), after = imagePlan(next);
  if (!sameModel(before.primary,after.primary) || !sameModel(before.fallback,after.fallback)) next.analyzeCaptures = false;
  if (!sameModel(before.primary,after.primary)) {
    next.imageFallbackProvider = next.imageFallbackModel = "";
    next.summaryImages = next.liveCanvas = false;
  } else if (after.fallback && !sameModel(before.fallback,after.fallback)) next.summaryImages = false;
  return next;
}

export function disconnectModels(current:Preferences, provider:string, model?:string) {
  const matches=(owner:string,id:string)=>owner===provider && (model===undefined || model===id);
  const patch:Partial<Preferences> = {};
  if (matches(current.provider,current.model)) patch.provider=patch.model="";
  for (const key of ["summary","summaryFallback","image","imageFallback","task","review","intake"] as const) {
    if (matches(current[`${key}Provider`],current[`${key}Model`])) patch[`${key}Provider`]=patch[`${key}Model`]="";
  }
  return Object.keys(patch).length ? updateModelPreferences(current,patch) : current;
}
