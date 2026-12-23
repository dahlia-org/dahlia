import { imagePlan, sameModel, samePlan, summaryPlan, validateModelChange, type GenerationKind } from "../../contract/generation-models";
import { agentChoice, agentModelKind } from "../../contract/agent-model";
import type { Preferences } from "../../contract/preferences";
import { modelID } from "../../contract/model-visibility";
import { thinkingLevels, type Model } from "../../contract/provider";
import type { SettingLabel } from "../../contract/setting-navigation";
import type { Change, Setting } from "./setting";

const groups = {
  summary:["summary.model","summary.reasoningEffort","summary.fallbackModel"],
  image:["summary.imageModel","summary.imageFallbackModel"],
};
const plans = {summary:summaryPlan,image:imagePlan};

export function modelGroup(id:unknown) {
  if (typeof id!=="string") return;
  if (agentModelKind(id)) return "agent";
  return (Object.keys(groups) as GenerationKind[]).find(kind=>groups[kind].includes(id));
}

export function selectedModel(choices:Model[],value:unknown) {
  const selected = choices.filter(item=>modelID(item)===value);
  if (value && selected.length!==1) throw new Error("Unavailable model");
  return selected[0];
}

function modelField(settings:Preferences,choices:Model[],slot:"summary"|"image"|"summaryFallback"|"imageFallback",id:string,label:SettingLabel):Setting {
  const image = slot==="image" || slot==="imageFallback";
  const value = modelID({provider:settings[`${slot}Provider`],model:settings[`${slot}Model`]});
  return {
    id,label,page:image ? "vision" : "generation",applies:"generation",value,defaultValue:"",options:["",...choices.map(modelID)],
    terms:slot.endsWith("Fallback") ? "フォールバック 失敗時" : undefined,
    reason:image && (settings.liveCanvas || settings.summaryImages || settings.analyzeCaptures) ? "Change image sharing and the model together in Settings." : undefined,
    patch:next=>{
      const selected = selectedModel(choices,next);
      return {[`${slot}Provider`]:selected?.provider ?? "",[`${slot}Model`]:selected?.model ?? ""};
    },
  };
}

export function modelSettings(settings:Preferences, models:Model[]):Setting[] {
  const vision = models.filter(item=>item.vision);
  return [
    modelField(settings,models,"summary","summary.model",{ja:"要約モデル",en:"Summary model"}),
    {id:"summary.reasoningEffort",page:"generation",applies:"generation",label:{ja:"要約の推論強度",en:"Summary reasoning effort"},
      value:settings.summaryThinking,defaultValue:"",options:["",...thinkingLevels],patch:next=>({summaryThinking:next as Preferences["summaryThinking"]})},
    modelField(settings,models,"summaryFallback","summary.fallbackModel",{ja:"要約の代替モデル",en:"Fallback summary model"}),
    modelField(settings,vision,"image","summary.imageModel",{ja:"画像認識モデル",en:"Vision model"}),
    modelField(settings,vision,"imageFallback","summary.imageFallbackModel",{ja:"画像認識の代替モデル",en:"Fallback vision model"}),
  ];
}

function isEffort(id:string) {
  return id==="summary.reasoningEffort" || !!agentModelKind(id) && id.endsWith("Effort");
}

export function needsModelOptions(setting:Setting) {
  return setting.id==="agents.chatEffort" || !!modelGroup(setting.id);
}

export function modelOptions(setting:Setting,settings:Preferences,models:Model[],filter:string) {
  if (setting.id==="agents.chatEffort") return {options:["",...models.find(item=>sameModel(item,settings))?.levels ?? []]};
  const kind = modelGroup(setting.id);
  if (!kind) return {options:setting.options};
  const primary = kind==="agent" ? agentChoice(setting.agent!,agentModelKind(setting.id)!) ?? undefined : plans[kind](settings).primary;
  if (isEffort(setting.id)) return {options:["",...models.find(item=>sameModel(item,primary))?.levels ?? []]};
  const excluded = kind!=="agent" && primary && setting.id===groups[kind].at(-1) ? modelID(primary) : undefined;
  const matches = setting.options!.filter(value=>!value || value!==excluded && String(value).toLowerCase().includes(filter));
  const options = matches.slice(0,41);
  const levelsByModel = kind!=="image" && !excluded ? Object.fromEntries(models.filter(item=>item.levels?.length && options.includes(modelID(item)))
    .map(item=>[modelID(item),item.levels])) : undefined;
  return {options,optionsTruncated:matches.length>41 || undefined,levelsByModel};
}

export function canonicalChoice(setting:Setting,value:unknown) {
  if (!modelGroup(setting.id) || isEffort(setting.id) || typeof value!=="string" || !value || setting.options?.includes(value)) return value;
  const matches = setting.options?.filter(option=>typeof option==="string" && option.slice(option.indexOf("/")+1)===value);
  return matches?.length===1 ? matches[0] : value;
}

function patched(previous:Preferences,changes:Change[]):Preferences {
  return Object.assign({...previous},...changes.map(change=>change.patch));
}

export function modelChanges(kind:GenerationKind,previous:Preferences,models:Model[],requested:Change[]) {
  const plan = plans[kind];
  const before = plan(previous);
  const changed = !sameModel(before.primary,plan(patched(previous,requested)).primary);
  const settings = modelSettings(previous,models);
  const changes = groups[kind].map(id=>{
    const explicit = requested.find(item=>item.setting.id===id);
    if (explicit) return explicit;
    const setting = settings.find(item=>item.id===id)!;
    const clear = changed && id===groups[kind].at(-1);
    return {setting,before:setting.value!,after:clear ? "" : setting.value!,patch:clear ? setting.patch!("") : {}};
  });
  const after = plan(patched(previous,changes));
  validateModelChange(kind,before,after,models);
  function matches(current:Preferences,available:Model[]) {
    if (!samePlan(before,plan(current)) || !samePlan(after,plan(patched(current,changes)))) return false;
    try { validateModelChange(kind,before,after,available); return true; }
    catch { return false; }
  }
  return {changes,matches};
}
