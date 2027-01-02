import type { AgentModelEdits, AgentModelState } from "../../contract/agent-model";

export function savedModelState(current:AgentModelState,edits:AgentModelEdits):AgentModelState {
  return {...current,
    unattended:edits.unattended ? edits.unattended.choice : current.unattended};
}
