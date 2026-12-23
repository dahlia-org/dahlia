import type { ChatTarget } from "../contract/assistant";
import type { WorkspaceChange } from "../contract/workspace";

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
  if (change.kind === "playback") return undefined;
  return "id" in change && change.kind !== "agents" ? change.id : undefined;
}

export function refreshMeeting(change: WorkspaceChange, id?: string) {
  if (change.kind === "preferences") return true;
  if (!id) return false;
  return change.kind === "meetings" ? change.ids.includes(id) : affectedMeeting(change) === id;
}

export function latestRequest() {
  let version = 0;
  return {
    cancel: () => { version++; },
    async run<Value>(load: () => Promise<Value>, commit: (value: Value) => void, fail: (reason: unknown) => void) {
      const pending = ++version;
      try {
        const value = await load();
        if (pending === version) commit(value);
      } catch (reason) {
        if (pending === version) fail(reason);
      }
    },
  };
}
