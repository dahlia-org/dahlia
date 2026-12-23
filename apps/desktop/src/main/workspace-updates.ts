import type { WorkspaceChange } from "../contract/workspace";

export function assistantUpdates({kind}:WorkspaceChange) {
  const turns = kind==="recordingStatus" || kind==="preferences" || kind==="agents" || kind==="conversation";
  const dispatch = turns || kind==="meeting" || kind==="meetings" || kind==="status";
  const waits = turns || kind==="tasks";
  return {turns,dispatch,waits,intake:waits || kind==="status"};
}

export function recordingUpdates(change:WorkspaceChange) {
  const {kind}=change;
  return {
    phase:kind==="recordings" || kind==="recordingStatus",
    notices:kind==="recordingStatus" || kind==="preferences" || kind==="playback" || kind==="calendar",
    activity:kind==="recordingStatus" || kind==="recordings" || kind==="playback" || kind==="status" ? change.id : undefined,
  };
}

export function imageUpdates(change:WorkspaceChange) {
  const preferences = change.kind==="preferences";
  return {
    checkConsent:preferences && change.providerAccounts,
    refresh:preferences || change.kind==="content" || change.kind==="meeting" || change.kind==="meetings",
    preferences,
  };
}
