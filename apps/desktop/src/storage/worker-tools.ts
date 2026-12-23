import type { Database } from "bun:sqlite";
import type { Agent } from "../contract/assistant";
import { approvalModes, type ApprovalChange, type ApprovalMode } from "../contract/tool-review";
import type { Task } from "../contract/tasks";
import { availableMeetingTools, workerPolicy, type MeetingSearchName } from "../contract/agent-tools";
import { toolPolicy } from "./agent-package/definition";

export function readWorkerApproval(value:unknown):ApprovalMode {
  return approvalModes.find(mode=>mode===value) ?? "ask";
}

export function saveWorkerApproval(db:Database,workspace:string,id:string,{previous,mode}:ApprovalChange) {
  if (!approvalModes.includes(mode) || !approvalModes.includes(previous) ||
      !db.run("UPDATE agents SET workerApproval=? WHERE workspace=? AND id=? AND workerApproval=?",[mode,workspace,id,previous]).changes) {
    throw new Error("ワーカーの承認方法を確認し直してください。");
  }
  return id;
}

export function workerRestrictions(patterns: string[]) {
  try {
    return toolPolicy({denied:[], workers:{denied:patterns}}).workers.denied;
  } catch { throw new Error("ワーカーの禁止設定を確認してください。"); }
}

export function readRestrictions(value: string) {
  try { return workerRestrictions(JSON.parse(value)); }
  catch { return null; }
}

export function agentToolPolicy(agent: Agent) {
  if (agent.workerDenied === null) throw new Error("ワーカーの禁止設定を確認してください。");
  return workerPolicy(agent.bundle?.tools, agent.workerDenied);
}

export function newSearchGrant(agent: Agent, requested?: readonly MeetingSearchName[]) {
  if (requested === undefined) return null;
  const allowed = availableMeetingTools(agentToolPolicy(agent), true);
  if (!Array.isArray(requested) || !requested.length || requested.length>allowed.length) throw new Error("会議の読み取り範囲を確認し直してください。");
  const grant = allowed.filter(name=>requested.includes(name));
  if (grant.length!==requested.length) throw new Error("会議の読み取り範囲を確認し直してください。");
  return JSON.stringify(grant);
}

export function workerSearchPolicy(agent: Agent, task: Task) {
  const policy = agentToolPolicy(agent);
  if (task.searchGrant === null) return;
  const grant:unknown = JSON.parse(task.searchGrant);
  if (task.agent !== agent.id || task.thread || task.meeting || !Array.isArray(grant)) {
    throw new Error("会議検索を許可できません。");
  }
  return {...policy, allowed:availableMeetingTools(policy, true).filter(name => grant.includes(name))};
}
