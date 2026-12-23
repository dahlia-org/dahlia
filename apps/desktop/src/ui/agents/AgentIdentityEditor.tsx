import { useState } from "react";
import { avatarFor } from "../../contract/agent-avatar";
import type { Client } from "../../contract/api";
import type { Agent, AgentIdentity } from "../../contract/assistant";
import { EditorDialog } from "../EditorDialog";
import { translate } from "../language";
import { AvatarPicker } from "./AvatarPicker";

type Fields=Partial<Omit<AgentIdentity,"id">>;

export function AgentIdentityFields({agent,change}:{agent:AgentIdentity;change:(fields:Fields)=>void}) {
  return <>
    <AvatarPicker agent={agent} change={change}/>
    <label data-setting="agent.name">{translate("Agent 名")}
      <input required maxLength={80} aria-label={translate("Agent 名")} value={agent.name} onChange={event=>change({name:event.target.value})}/>
    </label>
  </>;
}

type Props={api:Client;initial:AgentIdentity & Pick<Agent,"revision">;close:()=>void};

export function AgentIdentityEditor({api,initial,close}:Props) {
  const original=avatarFor(initial);
  const [draft,update]=useState(()=>({id:initial.id,name:initial.name,...original}));
  const dirty=draft.name.trim()!==initial.name || draft.avatar!==original.avatar || draft.color!==original.color;
  return <EditorDialog title={translate("名前とアイコンを変更")} focus="agent.name" submit={translate("保存")}
    disabled={!dirty || !draft.name.trim()} dirty={dirty} close={close} save={async()=>{
      await api.saveAgentIdentity({...draft,revision:initial.revision});
      close();
    }}>
    <div className="agent-identity identity-only">
      <AgentIdentityFields agent={draft} change={fields=>update(current=>({...current,...fields}))}/>
    </div>
  </EditorDialog>;
}
