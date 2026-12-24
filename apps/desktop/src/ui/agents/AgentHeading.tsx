import { useContext, useState } from "react";
import { FolderOpen, History, Settings2, SquareArrowOutUpRight } from "lucide-react";
import type { Client } from "../../contract/api";
import { ThreadPicker } from "../chat/ThreadPicker";
import type { ThreadShelf } from "../chat/thread-shelf";
import { ChatPlacement } from "../chat/window-placement";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentLinkButton } from "./AgentLinkButton";
import { AgentSwitcher } from "./AgentSwitcher";

// Rendered in the window's top bar so it lines up with the sidebar controls.
type Props={api:Client;place:AgentPlace;visit:(place:AgentPlace)=>void;shelf?:ThreadShelf;settings:()=>void;overlay?:boolean};

export function AgentHeading({api,place,visit,shelf,settings,overlay}:Props) {
  const {agents,counts}=useAgentDirectory();
  const current=agents?.find(agent=>agent.id===place.agent);
  const [history,browse]=useState(false);
  const placement=useContext(ChatPlacement);
  const chat=current && shelf?.target.scope==="agent" && shelf.target.id===current.id &&
    (!place.section || place.section==="chat") ? shelf : undefined;
  const location=chat && "thread" in place && place.thread!==undefined && {...chat.target,thread:place.thread,position:place.position};
  return <nav className="agent-heading electrobun-webkit-app-region-no-drag" inert={!!current && overlay} aria-label={translate("Agent のページ")}>
    <AgentSwitcher agents={agents ?? []} current={current} counts={counts} visit={visit} allInbox={!current && place.section==="inbox"}>
      {close=>current && <>
        <hr/>
        {chat && <button disabled={chat.disabled} onClick={()=>{close();browse(true);}}><History/>{translate("会話履歴")}</button>}
        {location && placement && !placement.detached(location) && <button disabled={chat?.disabled}
          onClick={()=>{close();placement.open(location);}}><SquareArrowOutUpRight/>{translate("別ウィンドウで開く")}</button>}
        <button onClick={()=>{close();visit({page:"ai",agent:current.id,section:"views"});}}><FolderOpen/>{translate("ホームとビュー")}</button>
        <AgentLinkButton chat write={()=>api.copyAgentLink({id:current.id})}/>
      </>}
    </AgentSwitcher>
    {current && <button className="agent-settings" aria-label={translate("Agent の設定")} onClick={settings}>
      <Settings2 aria-hidden/>
    </button>}
    {history && chat && <ThreadPicker api={api} {...chat} close={()=>browse(false)}/>}
  </nav>;
}
