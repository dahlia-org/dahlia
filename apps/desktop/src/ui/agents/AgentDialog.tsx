import { useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { EditorDialog } from "../EditorDialog";
import { requestError, translate } from "../language";
import { latestRequest } from "../workspace-changes";
import { AgentEditor } from "./AgentEditor";
import { AgentCreation } from "./AgentCreation";
import { AgentIdentityEditor } from "./AgentIdentityEditor";
import { AgentRemovalDialog } from "./AgentRemovalDialog";

export type EditorTarget = {create:"blank"|"templates"} | {agent:Agent|string;focus?:string;action?:"identity"|"remove"};
type Props = {target:EditorTarget; api:Client; changes:EventTarget; close:()=>void; created:(id:string)=>void; removed:(id:string)=>void};

export function AgentDialog({target,api,changes,close,created,removed}:Props) {
  const [removing,setRemoving]=useState(false);
  const [profile,receive]=useState<Agent>();
  const [error,fail]=useState("");
  const [revision,retry]=useState(0);
  useEffect(()=>{
    if (!("agent" in target) || typeof target.agent!=="string") return;
    const id=target.agent;
    const request=latestRequest();
    fail("");
    void request.run(()=>api.agentProfile({id}),receive,reason=>fail(requestError(reason)));
    return request.cancel;
  },[api,target,revision]);
  if ("create" in target) return <AgentCreation api={api} changes={changes} start={target.create} close={close}
    saved={id=>{close();created(id);}}/>;
  const initial=typeof target.agent==="string" ? profile : target.agent;
  if (!initial) return <EditorDialog title={translate("Agent の設定")} submit={translate("再試行")} disabled={!error}
    dirty={false} close={close} save={async()=>retry(value=>value+1)} error={error}>
    {!error && <p role="status">{translate("読み込み中…")}</p>}
  </EditorDialog>;
  const finishRemoval=()=>{close();removed(initial.id);};
  if (target.action==="remove" || removing) return <AgentRemovalDialog api={api} agent={initial} close={removing ? ()=>setRemoving(false) : close} removed={finishRemoval}/>;
  if (target.action==="identity") return <AgentIdentityEditor api={api} initial={initial} close={close}/>;
  return <AgentEditor api={api} changes={changes} initial={initial} focus={target.focus} close={close} saved={close} remove={()=>setRemoving(true)}/>;
}
