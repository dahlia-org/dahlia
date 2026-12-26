import { useState } from "react";
import { Bot, Inbox, MessageCircle, Settings2 } from "lucide-react";
import { useNewDraft } from "../chat/NewChatCommands";
import { hasUnread } from "../chat/thread-selection";
import { ThreadTime } from "../chat/RequestTime";
import type { ThreadShelf } from "../chat/thread-shelf";
import { agentOverlay, type WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import { inboxPlace, type AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { Unread } from "./Unread";
import { AgentOptions, AgentSwitcher } from "./AgentSwitcher";
import { Crumb } from "../Crumb";

const sections=[["inbox","受信箱",Inbox],["bots","Bots",Bot],["chat","チャット",MessageCircle]] as const;

type Props={place:AgentPlace;visit:(place:AgentPlace)=>void;shelf?:ThreadShelf;settings:()=>void;dock?:WorkspaceDock};

export function AgentHeading({place,visit,shelf,settings,dock}:Props) {
  const {agents,counts,edit}=useAgentDirectory();
  const current=agents?.find(agent=>agent.id===place.agent);
  const inbox=place.section==="inbox";
  const [section,label,SectionIcon]=inbox ? sections[0] : place.agent ? sections[1] : sections[2];
  const personal=section==="chat" && shelf?.target.scope==="personal" ? shelf : undefined;
  const start=useNewDraft(thread=>visit({page:"ai",thread}));
  const root={inbox:()=>visit(inboxPlace(place)),bots:undefined,chat:start};
  return <nav className="agent-heading electrobun-webkit-app-region-no-drag" aria-label={translate("パンくず")}
    inert={!!agentOverlay(dock,!!current)}>
    <Crumb triggerClass="agent-location" icon={<SectionIcon aria-hidden/>}
      label={translate(label)} title={translate("Bot のページ")} navigate={root[section]}>
      {close=><>
        {sections.map(([key,name,Icon])=>{
          const action=root[key] ?? (agents?.length===0 ? ()=>edit({create:"blank"}) : undefined);
          const select=action && (()=>{close();action();});
          if (key==="chat" || (key==="bots" && !agents?.length)) return <button key={key} disabled={!select} aria-current={key===section} onClick={select}>
            <Icon aria-hidden/>{translate(name)}
          </button>;
          return <Crumb key={key} nested triggerClass="agent-parent" current={key===section} navigate={select}
            badge={key==="inbox" && <Unread count={counts.total}/>} icon={<Icon aria-hidden/>} label={translate(name)} title={translate(name)}>
            {()=><AgentOptions place={place} inbox={key==="inbox"} visit={visit} close={close}/>}
          </Crumb>;
        })}
      </>}
    </Crumb>
    <span aria-hidden>/</span>
    {section==="chat" ? <Crumb label={personal?.selected?.title || translate("新しいチャット")} title={translate("チャット")}
      badge={personal?.threads.some(hasUnread) && <i className="reply-dot" role="img" aria-label={translate("未読")}/>}>
      {close=><>
        <button disabled={!personal?.drafts.canCreate || personal.disabled} onClick={()=>{close();start();}}>
          {translate("新しいチャット")}
        </button>
        {personal && <ChatOptions personal={personal} close={close}/>}
      </>}
    </Crumb> : <AgentSwitcher place={place} visit={visit}/>}
    {current && !inbox && <>
      <button className="agent-section" onClick={()=>visit({page:"ai",agent:current.id,section:"inbox"})}>
        <Inbox/><span>{translate("受信箱")}</span><Unread count={counts.byAgent[current.id]}/>
      </button>
      <button className="agent-settings" aria-label={translate("Bot の設定")} onClick={settings}>
        <Settings2 aria-hidden/>
      </button>
    </>}
  </nav>;
}

function ChatOptions({personal,close}:{personal:ThreadShelf;close:()=>void}) {
  const pageSize=25;
  const [limit,more]=useState(pageSize);
  const drafts=personal.drafts.items.slice(0,limit);
  const threads=personal.threads.slice(0,limit-drafts.length);
  const remaining=personal.drafts.items.length+personal.threads.length-limit;
  return <>
    {drafts.map(row=><button key={row.thread} disabled={personal.disabled}
      aria-current={row.thread===personal.drafts.current} onClick={()=>{close();personal.open(row.thread);}}>
      <span>{row.preview || translate("一時保存の下書き")}</span>
    </button>)}
    {threads.map(row=><button key={row.id} disabled={personal.disabled}
      aria-current={row.id===personal.selected?.id} onClick={()=>{close();personal.open(row.id);}}>
      <span>{row.title || translate("新しいチャット")}</span>
      {row.lastReplyAt!==undefined && <ThreadTime absolute timestamp={row.lastReplyAt}/>}
    </button>)}
    {remaining>0 && <button onClick={()=>more(limit+pageSize)}>
      {translate("さらに {0} 件表示",Math.min(remaining,pageSize))}
    </button>}
  </>;
}
