import type { ChatTarget } from "../contract/assistant";
import type { ActivitySnapshot, WorkspaceChange } from "../contract/workspace";

export function observeWorkspace(events: EventTarget, receive: (change: WorkspaceChange) => void) {
  const listener = (event: Event) => receive((event as CustomEvent<WorkspaceChange>).detail);
  events.addEventListener("changed", listener);
  return () => events.removeEventListener("changed", listener);
}

export function affectsConversation(change: WorkspaceChange, target: ChatTarget) {
  switch (change.kind) {
    case "outbox": return change.activityChanged && change.target.scope === target.scope && change.target.id === target.id;
    case "chatRead":
    case "conversation": return change.target.scope === target.scope && change.target.id === target.id;
    case "agents": return target.scope === "agent" && change.id === target.id;
    case "tasks": return !!change.result && target.scope === "agent" && change.agent === target.id;
    case "canvas": return !target.scope && change.id === target.id;
    default: return false;
  }
}

export function affectedMeeting(change: WorkspaceChange) {
  return "id" in change && change.kind !== "agents" ? change.id : undefined;
}

export function affectsMeeting(change: WorkspaceChange, id?: string) {
  if (change.kind === "preferences") return true;
  if (!id) return false;
  return change.kind === "meetings" ? change.ids.includes(id) : affectedMeeting(change) === id;
}

export function affectsActivity(change: WorkspaceChange, activity: ActivitySnapshot | undefined) {
  const tracked = (id: string) => activity?.transcriptionNotice?.id === id || Object.hasOwn(activity?.titles ?? {}, id);
  switch (change.kind) {
    case "recordingStatus":
    case "recordings":
    case "pending":
    case "summaries": return true;
    case "canvas": return activity?.job?.meeting === change.id && !!activity.job.canvasThread;
    case "meeting": return tracked(change.id);
    case "meetings": return change.ids.some(tracked);
    default: return false;
  }
}
