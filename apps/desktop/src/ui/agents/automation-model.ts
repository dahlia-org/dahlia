import { useEffect, useState } from "react";
import { sameChoice, type AgentModelEdit, type AgentModelEdits, type AgentModelKind, type AgentModelState } from "../../contract/agent-model";
import type { Client } from "../../contract/api";
import type { Model, ModelChoice } from "../../contract/provider";
import { translate } from "../language";
import { destinationLabel } from "../reasoning";
import { latestRequest, observeWorkspace } from "../workspace-changes";

export function automationLabel(state:AgentModelState,kind:AgentModelKind,catalog:Model[]|undefined) {
  const choice=state[kind];
  if (choice) return destinationLabel(choice,catalog);
  return translate("未選択");
}

export function savedModelState(current:AgentModelState,edits:AgentModelEdits):AgentModelState {
  return {...current,
    unattended:edits.unattended ? edits.unattended.choice : current.unattended};
}

export function useAgentModels(api:Client,changes:EventTarget,id?:string) {
  const [loaded,receive] = useState<{id?:string;state:AgentModelState}>();
  const current=loaded?.id===id ? loaded?.state : undefined;
  const [failed,setFailed] = useState(false);
  const [version,refresh] = useState(0);
  const [request]=useState(latestRequest);
  useEffect(()=>{
    const load = ()=>request.run(()=>api.agentModels({id}),state=>{
      receive({id,state});
      setFailed(false);
    },()=>setFailed(true));
    void load();
    const stop = observeWorkspace(changes,change=>{
      if (change.kind==="preferences" || change.kind==="agents" && (!change.id || change.id===id)) void load();
    });
    return ()=>{request.cancel();stop();};
  },[api,changes,id,version]);
  function saved(edits:AgentModelEdits) {
    request.cancel();
    receive(previous=>previous && {...previous,state:savedModelState(previous.state,edits)});
    refresh(previous=>previous+1);
  }
  return {current,failed,saved,reload:()=>refresh(previous=>previous+1)};
}

function useModelDraft(current:AgentModelState | undefined,kind:AgentModelKind) {
  const [edit,setEdit] = useState<AgentModelEdit>();
  const conflict = !!edit && !!current && !sameChoice(edit.expected,current[kind]);
  function select(choice:ModelChoice|null) {
    if (!current || conflict) return;
    setEdit(sameChoice(choice,current[kind]) ? undefined : {choice,expected:current[kind]});
  }
  return {kind,edit,select,conflict,reset:()=>setEdit(undefined)};
}

export function useAutomationDraft(api:Client,changes:EventTarget,id?:string) {
  const state=useAgentModels(api,changes,id);
  const unattended=useModelDraft(state.current,"unattended");
  const edits={unattended:unattended.edit};
  const dirty=!!unattended.edit;
  const blocked=unattended.conflict || dirty && state.failed;
  function acceptSaved() {
    if (!dirty) return;
    state.saved(edits);
    unattended.reset();
  }
  return {...state,unattended,edits,dirty,blocked,acceptSaved};
}
