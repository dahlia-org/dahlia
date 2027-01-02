import type { Client } from "../../contract/api";
import type { WorkspaceChange } from "../../contract/workspace";
import { createWorkspaceQuery } from "../workspace-query";

export function createAgentDirectory(api:Pick<Client,"agentRoster"|"inboxCounts">,changes:EventTarget) {
  return {
    roster:createWorkspaceQuery(changes,()=>api.agentRoster({}),event=>event.kind==="agents"),
    counts:createWorkspaceQuery(changes,()=>api.inboxCounts({}),event=>event.kind==="agents" || event.kind==="tasks"),
  };
}
export type AgentDirectory=ReturnType<typeof createAgentDirectory>;

export function createAgentProfileQuery(api:Pick<Client,"agentProfile">,changes:EventTarget,id:string) {
  return createWorkspaceQuery(changes,()=>api.agentProfile({id}),event=>event.kind==="agents" && (!event.id || event.id===id));
}

export function affectsAgentWork(event:WorkspaceChange,id?:string) {
  return event.kind==="tasks" && (id===undefined || !event.agent || event.agent===id) ||
    event.kind==="agents" && (id===undefined || !event.id || event.id===id);
}

export function watchAgentQuery<T>(changes:EventTarget,id:string,read:()=>Promise<T>) {
  const query=createWorkspaceQuery(changes,read,event=>affectsAgentWork(event,id) || event.kind==="preferences");
  query.watch();
  return query;
}
