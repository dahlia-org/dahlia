import { useState } from "react";
import { CalendarClock, ChevronDown, Clock3, Inbox, LayoutGrid, Plus } from "lucide-react";
import type { Thread } from "../../contract/assistant";
import { translate } from "../language";
import { inboxPlace, type AgentPlace } from "../navigation";
import { AgentAvatar } from "./AgentAvatar";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentRowActions } from "./AgentRowActions";
import { Unread } from "./Unread";
import "./agent-sidebar.css";

type Props = {showAutomations:()=>void; place?:AgentPlace; visit:(place:AgentPlace)=>void; dialogue?:Thread; otherSelected?:boolean};

export function AgentSidebar({showAutomations,place,visit,dialogue,otherSelected}:Props) {
  const {roster,counts,error,retry,edit}=useAgentDirectory();
  const [expanded,setExpanded]=useState(true);
  function create(start:"blank"|"templates") {
    setExpanded(true);
    edit({create:start});
  }
  const inboxButton = <button type="button" className="sidebar-inbox" aria-current={place?.section==="inbox" && !place.agent}
      onClick={()=>visit(inboxPlace(place))}>
      <Inbox/>{translate("受信箱")}<Unread count={counts.total}/>
    </button>;
  return <section className="agent-sidebar" aria-label={translate("すべての Bot")}>
    {inboxButton}
    <button type="button" className="sidebar-automations" onClick={showAutomations}><CalendarClock/>{translate("オートメーション")}</button>
    <div className="agent-sidebar-heading">
      <button type="button" aria-expanded={expanded} aria-controls="sidebar-agents" onClick={()=>setExpanded(!expanded)}>
        {translate("Bots")}<ChevronDown/>
      </button>
      {!!roster?.length && <button type="button" className="icon" aria-label={translate("Bot を作成")}
        onClick={()=>create("blank")}><Plus/></button>}
    </div>
    <div id="sidebar-agents" hidden={!expanded}>
      {error && !place && <button className="agent-retry" onClick={retry} aria-description={error}>{translate("再試行")}</button>}
      {roster?.map(agent=><AgentRowActions agent={agent} key={agent.id}>
        <button type="button" aria-current={!otherSelected && agent.id===place?.agent} aria-description={agent.name}
          onClick={()=>visit(place?.section==="inbox" ? inboxPlace(place,agent.id) : {page:"ai",agent:agent.id})}>
          <AgentAvatar profile={agent}/><bdi className="truncate">{agent.name}</bdi>
          {agent.id===place?.agent && dialogue?.activity && <Clock3 aria-label={translate(dialogue.activity==="running" ? "実行中" : "待機中")}/>}
          {agent.id===place?.agent && dialogue?.unreadReply && <i className="reply-dot" role="img" aria-label={translate("未読")}/>}
          <Unread count={counts.byAgent[agent.id]}/>
        </button>
      </AgentRowActions>)}
      {roster?.length===0 && <div className="agent-sidebar-start">
        <button type="button" onClick={()=>create("blank")}><Plus/>{translate("新規作成")}</button>
        <button type="button" onClick={()=>create("templates")}><LayoutGrid/>{translate("テンプレート")}</button>
      </div>}
    </div>
  </section>;
}
