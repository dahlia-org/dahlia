import { Bot } from "lucide-react";
import { Crumb } from "../Crumb";
import { translate } from "../language";
import { inboxPlace, type AgentPlace } from "../navigation";
import { AgentAvatar } from "./AgentAvatar";
import { useAgentDirectory } from "./AgentDirectory";
import { Unread } from "./Unread";

type Props = {place:AgentPlace; visit:(place:AgentPlace)=>void};

export function AgentOptions({place,visit,close,inbox=place.section==="inbox"}:Props & {close:()=>void;inbox?:boolean}) {
  const {agents,counts,edit}=useAgentDirectory();
  const active=inbox ? place.section==="inbox" : place.section!=="inbox" && !!place.agent;
  function select(agent?:string) {
    close();
    visit(inbox ? inboxPlace(place,agent) : {page:"ai",agent});
  }
  return <>
    {inbox && <button aria-current={active && !place.agent} onClick={()=>select()}>
      <Bot className="all-bots"/>{translate("すべての Bots")}<Unread count={counts.total}/>
    </button>}
    {agents?.map(agent=><button key={agent.id} aria-current={active && agent.id===place.agent} onClick={()=>select(agent.id)}>
      <AgentAvatar profile={agent}/><span>{agent.name}</span><Unread count={counts.byAgent[agent.id]}/>
    </button>)}
    {!inbox && agents?.length===0 && <button onClick={()=>{close();edit({create:"blank"});}}>{translate("Bot を作成")}</button>}
  </>;
}

export function AgentSwitcher({place,visit}:Props) {
  const {agents}=useAgentDirectory();
  const current=agents?.find(agent=>agent.id===place.agent);
  const label=current?.name ?? translate(place.agent ? "読み込み中…" : "すべての Bots");
  return <Crumb icon={current ? <AgentAvatar profile={current}/> : <Bot className="all-bots"/>} label={label} title={translate("Bots")}>
    {close=><AgentOptions place={place} visit={visit} close={close}/>}
  </Crumb>;
}
