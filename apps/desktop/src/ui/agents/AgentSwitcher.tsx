import type { ReactNode } from "react";
import { Check, Inbox, MessageCircle } from "lucide-react";
import type { Agent } from "../../contract/assistant";
import type { InboxCounts } from "../../contract/tasks";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { AgentAvatar } from "./AgentAvatar";
import { AgentCrumb } from "./AgentCrumb";
import { Unread } from "./Unread";

type Props = {
  agents: Agent[]; current?: Agent; counts: InboxCounts;
  inbox?: Extract<AgentPlace,{section:"inbox"}>;
  visit: (place: AgentPlace) => void; children?:(close:()=>void)=>ReactNode;
};

export function AgentSwitcher({agents,current,counts,inbox,visit,children}:Props) {
  const root=inbox ? translate("すべてのエージェント") : translate("チャット");
  const RootIcon=inbox ? Inbox : MessageCircle;
  const label=current?.name ?? (inbox?.agent ? translate("読み込み中…") : root);
  function select(agent?:string) {
    visit(inbox ? {...inbox,agent,before:undefined} : {page:"ai",agent});
  }
  return <AgentCrumb icon={current && <AgentAvatar profile={current}/>} label={label} title={inbox ? translate("エージェント") : translate("対話相手")}>
    {close=><>
      <button onClick={()=>{close();select();}}><RootIcon/>{root}{!current && <Check/>}</button>
      {!inbox && !current && <button onClick={()=>{close();visit({page:"ai",section:"inbox"});}}>
        <Inbox/>{translate("受信箱")}<Unread count={counts.total}/>
      </button>}
      {!!agents.length && <hr/>}
      {agents.map(agent=><button key={agent.id} aria-current={agent.id===current?.id}
        onClick={()=>{close();select(agent.id);}}>
        <AgentAvatar profile={agent}/><span>{agent.name}</span>
        <Unread count={counts.byAgent[agent.id]}/>{agent.id===current?.id && <Check/>}
      </button>)}
      {children?.(close)}
    </>}
  </AgentCrumb>;
}
