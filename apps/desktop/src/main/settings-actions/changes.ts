import { validatePreferences, type Preferences } from "../../contract/preferences";
import { agentModelKind, agentModelKinds } from "../../contract/agent-model";
import type { Model } from "../../contract/provider";
import type { MeetingApplication } from "../../contract/meeting-links";
import type { SettingValue, SettingsReview } from "../../contract/setting-navigation";
import type { AgentPreference, PreferenceStore } from "../../storage/preferences";
import { string, type Args } from "../tool-input";
import { settingsCatalog } from "./catalog";
import { canonicalChoice, modelChanges, modelGroup } from "./models";
import { agentModelChanges } from "./agent-models";
import type { Change } from "./setting";

type Group = {changes:Change[]; matches?:(current:Preferences,available:Model[])=>boolean};
type Conflict = {id:string; agent?:string; current?:SettingValue};
type Context = {preferences:PreferenceStore; workspace:string; agent?:string};

export function findAgent(context:Context, target:unknown) {
  const name = target===undefined ? context.agent : string(target);
  if (name===undefined) return;
  const agent = name && name.length<=256 && context.preferences.agentPreference(name);
  if (!agent || context.agent && context.agent!==agent.id) throw new Error("Agent unavailable or ambiguous");
  return agent;
}

function validatePlan(previous:Preferences,changes:Change[]) {
  const patch:Partial<Preferences> = {};
  for (const change of changes) if (!change.setting.agent) Object.assign(patch,change.patch);
  if (!Object.keys(patch).length) return previous;
  const next = validatePreferences({...previous,...patch});
  if (next.autoSummary && !next.summaryModel && !next.model) throw new Error("Summary model required");
  return next;
}

function describe({setting,before,after}:Change,workspace:string) {
  return {id:setting.id,before,after,applies:setting.applies,
    agent:setting.agent?.id,workspace:setting.scope==="workspace" ? workspace : undefined};
}

function proposal(context:Context,previous:Preferences,models:Model[],input:unknown,applications:MeetingApplication[]) {
  if (!Array.isArray(input) || !input.length || input.length>32) throw new Error("Invalid changes");
  const seen = new Set<string>();
  const changes:Change[] = [];
  const conflicts:Conflict[] = [];
  const catalog = settingsCatalog(previous,models,undefined,applications);
  for (const item of input) {
    if (!item || typeof item!=="object" || Array.isArray(item) ||
      Object.keys(item).some(key=>!["id","value","expected","workspace","agent"].includes(key))) throw new Error("Invalid change");
    const {id,workspace,agent:target} = item as Args;
    const agent = id==="agent.language" || modelGroup(id)==="agent" ? findAgent(context,target) : undefined;
    const setting = (agent ? settingsCatalog(previous,models,agent) : catalog).find(entry=>entry.id===id);
    if (!setting?.patch || setting.value===undefined || setting.reason || target!==undefined && !agent ||
      workspace!==(setting.scope==="workspace" ? context.workspace : undefined)) throw new Error("Not editable");
    const identity = JSON.stringify([id,agent?.id]);
    if (seen.has(identity)) throw new Error("Duplicate setting");
    seen.add(identity);
    const value = canonicalChoice(setting,item.value), expected = canonicalChoice(setting,item.expected);
    if (expected!==undefined && expected!==setting.value) conflicts.push({id:setting.id,agent:agent?.id,current:setting.value});
    if (!(value===setting.value && expected===value) && !setting.options?.some(option=>option===value)) throw new Error("Invalid choice");
    if (value===setting.value && !modelGroup(id)) continue;
    const after = value as SettingValue;
    changes.push({setting,before:setting.value,after,patch:after===setting.value ? {} : setting.patch(after)});
  }
  const groups:Group[] = changes.filter(change=>!modelGroup(change.setting.id)).map(change=>({changes:[change]}));
  for (const kind of ["summary","image"] as const) {
    const requested = changes.filter(change=>modelGroup(change.setting.id)===kind);
    if (requested.some(change=>change.before!==change.after)) groups.push(modelChanges(kind,previous,models,requested));
  }
  for (const kind of agentModelKinds) {
    const agentModels = changes.filter(item=>agentModelKind(item.setting.id)===kind);
    for (const requested of Map.groupBy(agentModels,item=>item.setting.agent!.id).values()) {
      if (requested.some(change=>change.before!==change.after)) groups.push(agentModelChanges(previous,models,requested,kind));
    }
  }
  validatePlan(previous,groups.flatMap(group=>group.changes));
  return {groups,conflicts};
}

export function prepareSettings(context:Context,models:Model[],input:unknown,applications:MeetingApplication[]=[]) {
  const {preferences,workspace} = context;
  const {groups,conflicts} = proposal(context,preferences.read(),models,input,applications);
  if (conflicts.length || !groups.length) return {result:{applied:[],conflicts}};
  const changes = groups.flatMap(group=>group.changes).filter(change=>change.before!==change.after);
  const review:SettingsReview = {kind:"settings",changes:changes.map(change=>({
    ...describe(change,workspace),label:change.setting.label,agent:change.setting.agent?.name,
  }))};
  function commit(available:Model[],installed:MeetingApplication[]=[]) {
    return preferences.edit(previous=>{
      const accepted:Change[] = [];
      const agents = new Map<string,AgentPreference>();
      const skipped:Conflict[] = [];
      const catalog = settingsCatalog(previous,available,undefined,installed);
      for (const group of groups) {
        const target = group.changes[0]!.setting.agent;
        const agent = target && preferences.agentPreference(target.id);
        const entries = agent ? settingsCatalog(previous,available,agent) : catalog;
        const stale = group.changes.some(({setting,before,after,patch})=>{
          const current = entries.find(entry=>entry.id===setting.id);
          if (!current?.patch || current.reason || current.value!==before || agent?.id!==target?.id || agent?.name!==target?.name) return true;
          if (before===after) return false;
          try { return !current.options?.includes(after) || JSON.stringify(current.patch(after))!==JSON.stringify(patch); }
          catch { return true; }
        });
        if (stale || group.matches && !group.matches(previous,available)) {
          for (const {setting} of group.changes) skipped.push({id:setting.id,agent:target?.id,current:entries.find(entry=>entry.id===setting.id)?.value});
          continue;
        }
        if (agent) agents.set(agent.id,Object.assign(agents.get(agent.id) ?? {...agent},...group.changes.map(change=>change.patch)));
        accepted.push(...group.changes);
      }
      const next = validatePlan(previous,accepted);
      return {next,agents:[...agents.values()],result:{applied:accepted.map(change=>describe(change,workspace)),conflicts:skipped}};
    });
  }
  return {review,commit};
}
