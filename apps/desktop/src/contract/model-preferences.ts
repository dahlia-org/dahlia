import type { Preferences } from "./preferences";
import { imagePlan, sameModel, summaryPlan } from "./generation-models";

export function updateModelPreferences(previous:Preferences, patch:Partial<Preferences>):Preferences {
  const next = {...previous,...patch};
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

export function disconnectModels(current:Preferences, host:string) {
  const patch:Partial<Preferences> = {};
  // Clearing an explicit destination would otherwise route automation to the chat default.
  if (current.summaryProvider===host) patch.autoSummary=false;
  if (current.dreamProvider===host) patch.memoryReview=false;
  if (current.provider===host) patch.provider=patch.model="";
  for (const key of ["summary","summaryFallback","image","imageFallback","dream"] as const) {
    if (current[`${key}Provider`]===host) patch[`${key}Provider`]=patch[`${key}Model`]="";
  }
  return Object.keys(patch).length ? updateModelPreferences(current,patch) : current;
}
