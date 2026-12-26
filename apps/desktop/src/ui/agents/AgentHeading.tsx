import { useContext, useState } from "react";
import { Check, FolderOpen, History, Inbox, MessageCircle, Settings2, SquareArrowOutUpRight } from "lucide-react";
import type { Client } from "../../contract/api";
import { ThreadPicker } from "../chat/ThreadPicker";
import type { ThreadShelf } from "../chat/thread-shelf";
import { ChatPlacement } from "../chat/window-placement";
import { agentOverlay, type WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentLinkButton } from "./AgentLinkButton";
import { Unread } from "./Unread";
import { AgentSwitcher } from "./AgentSwitcher";
import { AgentCrumb } from "./AgentCrumb";

const sections=[["chat","チャット",MessageCircle],["inbox","受信箱",Inbox]] as const;

type Props={api:Client;place:AgentPlace;visit:(place:AgentPlace)=>void;shelf?:ThreadShelf;settings:()=>void;dock?:WorkspaceDock};

export function AgentHeading({api,place,visit,shelf,settings,dock}:Props) {
  const {agents,counts}=useAgentDirectory();
  const current=agents?.find(agent=>agent.id===place.agent);
  const [history,browse]=useState(false);
  const placement=useContext(ChatPlacement);
  if (agentOverlay(dock,!!current)) return null;
  const matches=current ? shelf?.target.scope==="agent" && shelf.target.id===current.id
    : !place.agent && shelf?.target.scope==="personal" && !shelf.selected;
  const chat=matches && (!place.section || place.section==="chat") ? shelf : undefined;
  const location=chat && "thread" in place && place.thread!==undefined && {...chat.target,thread:place.thread,position:place.position};
  const inbox=place.section==="inbox" ? place : undefined;
  const views=place.section==="views" || place.section==="view";
  const [section,label,SectionIcon]=inbox ? sections[1] : sections[0];
  return <nav className="agent-heading electrobun-webkit-app-region-no-drag" aria-label={translate("Bot のページ")}>
    {(current || inbox) && <>
      {views ? <span className="agent-location"><FolderOpen aria-hidden/>{translate("ホームとビュー")}</span>
        : <AgentCrumb triggerClass="agent-location" icon={<SectionIcon aria-hidden/>} label={translate(label)} title={translate("Bot のページ")}>
          {close=>sections.map(([key,name,Icon])=><button key={key} aria-current={key===section} onClick={()=>{
            close();
            if (key!==section) visit({page:"ai",agent:place.agent,section:key});
          }}><Icon aria-hidden/>{translate(name)}{key===section && <Check aria-hidden/>}</button>)}
        </AgentCrumb>}
      <span aria-hidden>/</span>
    </>}
    <AgentSwitcher agents={agents ?? []} current={current} counts={counts} inbox={inbox} visit={visit}>
      {close=>!inbox && (current || chat) && <>
        <hr/>
        {chat && <button disabled={chat.disabled} onClick={()=>{close();browse(true);}}><History/>{translate("会話履歴")}</button>}
        {location && placement && !placement.detached(location) && <button disabled={chat?.disabled}
          onClick={()=>{close();placement.open(location);}}><SquareArrowOutUpRight/>{translate("別ウィンドウで開く")}</button>}
        {current && <button onClick={()=>{close();visit({page:"ai",agent:current.id,section:"views"});}}><FolderOpen/>{translate("ホームとビュー")}</button>}
        {current && <AgentLinkButton chat write={()=>api.copyAgentLink({id:current.id})}/>}
      </>}
    </AgentSwitcher>
    {current && (place.section==="inbox"
      ? <button className="agent-section" aria-label={translate("チャット")} onClick={()=>visit({page:"ai",agent:current.id})}><MessageCircle/><span>{translate("チャット")}</span></button>
      : <button className="agent-section" onClick={()=>visit({page:"ai",agent:current.id,section:"inbox"})}>
          <Inbox/><span>{translate("受信箱")}</span><Unread count={counts.byAgent[current.id]}/>
        </button>)}
    {current && <button className="agent-settings" aria-label={translate("Bot の設定")} onClick={settings}>
      <Settings2 aria-hidden/>
    </button>}
    {history && chat && <ThreadPicker api={api} {...chat} close={()=>browse(false)}/>}
  </nav>;
}
