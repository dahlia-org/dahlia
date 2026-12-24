export type AgentToolPolicy = {allowed?: string[]; denied: string[]; workers: {denied: string[]}};

export const meetingSearchNames = ["query_meetings", "query_projects", "get_meetings", "get_meeting_transcript"] as const;
export type MeetingSearchName = typeof meetingSearchNames[number];
export const allMeetingTools = "mcp__dahlia__*";

export function workerPolicy(policy: AgentToolPolicy | undefined, denied: string[] = []): AgentToolPolicy {
  const inherited = policy?.workers.denied ?? [];
  return {allowed:policy?.allowed, denied:policy?.denied ?? [], workers:{denied:[...new Set([...inherited, ...denied])]}};
}

export function chatToolPolicy(agent?:{bundle?:{tools:AgentToolPolicy};workerDenied?:string[]|null},worker=false) {
  return restrictedTools(agent?.bundle?.tools,agent?.workerDenied,worker);
}

export function restrictedTools(policy:AgentToolPolicy|undefined,local?:string[]|null,worker=false) {
  const denied=local===null ? ["*"] : local ?? [];
  const extra=worker ? [...denied,...(policy?.workers.denied ?? [])] : denied;
  if (!extra.length) return policy;
  return {allowed:policy?.allowed,denied:[...(policy?.denied ?? []),...extra],workers:policy?.workers ?? {denied:[]}};
}

export function availableMeetingTools(policy?: AgentToolPolicy, worker = false) {
  return meetingSearchNames.filter(name => allowsMeetingTool(policy, name, worker));
}

export function workerMeetingTools(policy?: AgentToolPolicy, denied?: string[] | null) {
  return denied === null ? [] : availableMeetingTools(workerPolicy(policy, denied), true);
}

function matches(pattern: string, name: string) {
  const parts = pattern.split("*");
  if (parts.length === 1) return pattern === name;
  const prefix = parts.shift()!;
  const suffix = parts.pop()!;
  if (!name.startsWith(prefix) || !name.endsWith(suffix)) return false;
  let start = prefix.length;
  for (const part of parts) {
    const index = name.indexOf(part, start);
    if (index < 0) return false;
    start = index + part.length;
  }
  return start + suffix.length <= name.length;
}

function matchesMeetingTool(pattern: string, name: string) {
  return matches(pattern, name) || matches(pattern, `mcp__dahlia__${name}`);
}

export function allowsMeetingTool(policy: AgentToolPolicy | undefined, name: string, worker = false) {
  if (!policy) return true;
  const applies = (pattern: string) => matchesMeetingTool(pattern, name);
  return !policy.denied.some(applies) && !(worker && policy.workers.denied.some(applies)) &&
    (policy.allowed === undefined || policy.allowed.some(applies));
}

function exactTool(pattern:string, name:MeetingSearchName) {
  return pattern===name || pattern===`mcp__dahlia__${name}`;
}

export function workerToolLock(policy:AgentToolPolicy | undefined, denied:string[], name:MeetingSearchName) {
  if (!allowsMeetingTool(policy,name)) return "package";
  if (denied.includes(allMeetingTools)) return "paused";
  if (denied.some(pattern=>!exactTool(pattern,name) && matchesMeetingTool(pattern,name))) return "pattern";
}

export function toggleWorkerTool(policy:AgentToolPolicy | undefined, denied:string[], name:MeetingSearchName) {
  if (workerToolLock(policy,denied,name)) return denied;
  const rest = denied.filter(pattern=>!exactTool(pattern,name));
  return rest.length===denied.length ? [...denied,name] : rest;
}

export function allowsUnboundServices(policy?: AgentToolPolicy) {
  return policy?.allowed === undefined && !policy?.denied.length;
}

export function allowsAgentTool(policy: AgentToolPolicy | undefined, name: string, worker = false) {
  const applies = (pattern:string) => matches(pattern,name);
  return !policy || !policy.denied.some(applies) && !(worker && policy.workers.denied.some(applies)) &&
    (policy.allowed === undefined || policy.allowed.some(applies));
}

export function allowsIntakeRead(policy: AgentToolPolicy, server: string, name: string) {
  return !!name && !/[\s\p{Cc}\p{Cf}]/u.test(name) && allowsAgentTool(policy,`mcp__${server}__${name}`,true);
}

export function canRecordIntake(policy: AgentToolPolicy | undefined, denied?: string[] | null) {
  return denied !== null && allowsAgentTool(workerPolicy(policy,denied),"event_record",true);
}
