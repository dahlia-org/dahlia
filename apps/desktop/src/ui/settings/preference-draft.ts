import type { Preferences } from "../../contract/preferences";
import { imagePlan, sameModel, summaryPlan } from "../../contract/generation-models";

type Key = keyof Preferences;
export type PreferenceDraft = {base:Preferences; value:Preferences; conflicts:Key[]};

const groups:Key[][] = [
  ["meetingDetection","notifyCall","reminders","notificationPresentation"],
  ["customRanking","searchWeights"],
  ["translateCaptions","translateTo"],
  ["reviewProvider","reviewModel"],
  ["provider","model","chatThinking","summaryProvider","summaryModel","summaryThinking","summaryFallbackProvider","summaryFallbackModel","autoSummary"],
  ["imageProvider","imageModel","imageFallbackProvider","imageFallbackModel","summaryImages","liveCanvas","analyzeCaptures"],
  ["agentMemory","memoryReview","dreamProvider","dreamModel","dreamThinking"],["profilePath","profile"],["calendarSource","calendar","calendarSelection"],
];

export function updateDraft(previous:Preferences, patch:Partial<Preferences>):Preferences {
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

export function mergePreferences(draft:PreferenceDraft | undefined, incoming:Preferences):PreferenceDraft {
  if (!draft) return {base:incoming,value:incoming,conflicts:[]};
  const value = {...incoming};
  const conflicts:Key[] = [];
  const changed = (left:Preferences,right:Preferences,key:Key)=>JSON.stringify(left[key])!==JSON.stringify(right[key]);
  const keys = Object.keys(incoming) as Key[];
  const independent = keys.filter(key=>!groups.some(group=>group.includes(key)));
  for (const group of [...groups,...independent.map(key=>[key])]) {
    if (!group.some(key=>changed(draft.base,draft.value,key)) || !group.some(key=>changed(incoming,draft.value,key))) continue;
    if (group.some(key=>draft.conflicts.includes(key) || changed(draft.base,incoming,key))) conflicts.push(...group);
    for (const key of group) Object.assign(value,{[key]:draft.value[key]});
  }
  return {base:incoming,value,conflicts};
}

export function resolvePreferences(draft:PreferenceDraft,keepEdits:boolean):PreferenceDraft {
  const value = {...draft.value};
  if (!keepEdits) for (const key of draft.conflicts) Object.assign(value,{[key]:draft.base[key]});
  return {...draft,value,conflicts:[]};
}
