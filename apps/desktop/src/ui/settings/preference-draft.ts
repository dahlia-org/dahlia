import type { Preferences } from "../../contract/preferences";
export { updateModelPreferences as updateDraft } from "../../contract/model-preferences";

type Key = keyof Preferences;
export type PreferenceDraft = {base:Preferences; value:Preferences; conflicts:Key[]};

const groups:Key[][] = [
  ["meetingDetection","notifyCall","reminders","notificationPresentation"],
  ["customRanking","searchWeights"],
  ["translateCaptions","translateTo"],
  ["taskProvider","taskModel"],["reviewProvider","reviewModel"],
  ["provider","model","chatThinking"],["summaryProvider","summaryModel","summaryThinking","summaryFallbackProvider","summaryFallbackModel","autoSummary"],
  ["imageProvider","imageModel","imageFallbackProvider","imageFallbackModel","summaryImages","liveCanvas","analyzeCaptures"],
  ["memoryReview","dreamProvider","dreamModel","dreamThinking"],["profilePath","profile"],["calendarSource","calendar","calendarSelection"],
];

export function preferenceGroups(settings:Preferences) {
  const keys = Object.keys(settings) as Key[];
  return [...groups,...keys.filter(key=>!groups.some(group=>group.includes(key))).map(key=>[key])];
}

export function mergePreferences(draft:PreferenceDraft | undefined, incoming:Preferences, saving?:{snapshot:Preferences;baseline:Preferences}):PreferenceDraft {
  if (!draft) return {base:incoming,value:incoming,conflicts:[]};
  const value = {...incoming};
  const conflicts:Key[] = [];
  const changed = (left:Preferences,right:Preferences,key:Key)=>JSON.stringify(left[key])!==JSON.stringify(right[key]);
  for (const group of preferenceGroups(incoming)) {
    const submitted = saving && group.some(key=>changed(saving.baseline,saving.snapshot,key));
    // Either writer can publish the submitted value. Keep later edits against that durable baseline.
    if (submitted && group.every(key=>!changed(incoming,saving.snapshot,key))) {
      for (const key of group) Object.assign(value,{[key]:draft.value[key]});
      continue;
    }
    if (!submitted && !group.some(key=>changed(draft.base,draft.value,key))) continue;
    if (!group.some(key=>changed(incoming,draft.value,key))) continue;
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
