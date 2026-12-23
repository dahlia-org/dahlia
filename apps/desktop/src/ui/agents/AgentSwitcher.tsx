import type { ReactNode } from "react";
import { Check, MessageCircle } from "lucide-react";
import type { Agent } from "../../contract/assistant";
import type { InboxCounts } from "../../contract/tasks";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { AgentAvatar } from "./AgentAvatar";
import { AgentCrumb } from "./AgentCrumb";
import { Unread } from "./Unread";

type Props = {
  agents: Agent[]; current?: Agent; counts: InboxCounts; allInbox: boolean;
  visit: (place: AgentPlace) => void; children:(close:()=>void)=>ReactNode;
};

export function AgentSwitcher({agents,current,counts,allInbox,visit,children}:Props) {
  const label=current?.name ?? (allInbox ? translate("すべての Agent") : translate("チャット"));
  return <AgentCrumb icon={current && <AgentAvatar profile={current}/>} label={label} title={translate("対話相手")}>
    {close=><>
      <button onClick={()=>{close();visit({page:"ai"});}}><MessageCircle/>{translate("チャット")}{!current && !allInbox && <Check/>}</button>
      {!!agents.length && <hr/>}
      {agents.map(agent=><button key={agent.id} aria-current={agent.id===current?.id}
        onClick={()=>{close();visit({page:"ai",agent:agent.id});}}>
        <AgentAvatar profile={agent}/><span>{agent.name}</span>
        <Unread count={counts.byAgent[agent.id]}/>{agent.id===current?.id && <Check/>}
      </button>)}
      {children(close)}
    </>}
  </AgentCrumb>;
}
