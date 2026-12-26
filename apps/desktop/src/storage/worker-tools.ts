import type { Agent } from "../contract/assistant";
import type { Task } from "../contract/tasks";
import { availableMeetingTools, chatToolPolicy, meetingSearchNames, type MeetingSearchName } from "../contract/agent-tools";
import { toolPolicy } from "./agent-package/definition";

export function workerRestrictions(patterns: string[]) {
  try {
    return toolPolicy({denied:[], workers:{denied:patterns}}).workers.denied;
  } catch { throw new Error("Bot の禁止設定を確認してください。"); }
}

export function readRestrictions(value: string) {
  try { return workerRestrictions(JSON.parse(value)); }
  catch { return null; }
}

export function agentToolPolicy(agent: Agent) {
  if (agent.workerDenied === null) throw new Error("Bot の禁止設定を確認してください。");
  return chatToolPolicy(agent) ?? {denied:[],workers:{denied:[]}};
}

export function newSearchGrant(agent: Agent, requested?: readonly MeetingSearchName[]) {
  if (requested === undefined) return null;
  const allowed = availableMeetingTools(agentToolPolicy(agent), true);
  if (!Array.isArray(requested) || !requested.length || requested.length>allowed.length) throw new Error("会議の読み取り範囲を確認し直してください。");
  const grant = allowed.filter(name=>requested.includes(name));
  if (grant.length!==requested.length) throw new Error("会議の読み取り範囲を確認し直してください。");
  return JSON.stringify(grant);
}

export function readSearchGrant(raw:string):MeetingSearchName[] {
  const grant:unknown = JSON.parse(raw);
  if (!Array.isArray(grant) || !grant.length
    || new Set(grant).size !== grant.length || !grant.every(name => meetingSearchNames.includes(name))) {
    throw new Error("会議検索を許可できません。");
  }
  return grant;
}

export function workerSearchPolicy(agent: Agent, task: Task) {
  const policy = agentToolPolicy(agent);
  if (task.searchGrant === null) return;
  if (task.agent !== agent.id || task.thread || task.meeting) throw new Error("会議検索を許可できません。");
  const grant=readSearchGrant(task.searchGrant);
  return {...policy, allowed:availableMeetingTools(policy, true).filter(name => grant.includes(name))};
}
