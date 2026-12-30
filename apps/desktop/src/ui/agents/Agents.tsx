import { useEffect, useState, type RefObject } from "react";
import type { Client } from "../../contract/api";
import type { AgentDestination } from "../../contract/setting-navigation";
import { ApprovalPanel, type ApprovalControls } from "../chat/ApprovalPicker";
import { Chat } from "../Chat";
import { useChatCatalog } from "../chat/ChatModel";
import { ModelCatalog } from "../model-catalog";
import { agentOverlay, type WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentDock } from "./AgentDock";
import { AgentViews } from "./AgentViews";
import { AgentViewEditor } from "./AgentViewEditor";
import { useAgentViews } from "./useAgentViews";
import { Inbox } from "./Inbox";
type Props = {
  settings:RefObject<(()=>void)|null>;
  api: Client; changes: EventTarget; workspace: string; configureChat?: () => void;
  place: AgentPlace; visit: (place: AgentPlace) => void;
  editAgent?:AgentDestination | {agent:string}; handled:()=>void; dock?:WorkspaceDock;
  resolveThread: (thread: string) => void;
};

export function Agents({settings,api, changes, workspace, configureChat, place, visit, resolveThread,editAgent,handled,dock}: Props) {
  const approvalPanel=useState<ApprovalControls>();
  const models=useChatCatalog(api,changes);
  const {agents, error, retry, edit:setEditor} = useAgentDirectory();
  const current = agents?.find(agent => agent.id === place.agent);
  useEffect(()=>{
    if (!editAgent || !agents) return;
    if (current?.id===editAgent.agent) {
      if ("focus" in editAgent) setEditor({agent:current,focus:editAgent.focus});
      else settings.current?.();
    }
    handled();
  },[editAgent,agents,current,setEditor,handled,settings]);
  const views=useAgentViews(api,place,visit);
  const thread = "thread" in place ? place.thread : undefined;
  const position = "position" in place ? place.position : undefined;
  const missing = place.agent && !current;
  const overlay=agentOverlay(dock,!!current);
  const obscured=!!overlay;
  return <ApprovalPanel.Provider value={approvalPanel}><ModelCatalog.Provider value={models}><div className="panel agents" inert={obscured}>
    {error && <div className="actions" role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>}
    {views.failure && <div className="actions" role="alert">{views.failure}<button onClick={views.dismiss}>{translate("閉じる")}</button></div>}
    {views.editing && <AgentViewEditor initial={views.editing.initial} save={views.save} close={views.close}/>}
    {missing ? <p className="empty">{agents ? translate("Bot が見つかりません。") : translate("読み込み中…")}</p>
      : place.section === "inbox" ? <Inbox key={`${place.agent}:${place.filter}:${place.before}`} api={api} changes={changes}
          agents={agents ?? []} current={current} settings={()=>current && setEditor({agent:current,focus:"agent.automation"})} place={place} visit={visit}/>
      : (place.section === "views" || place.section === "view") && current ? <AgentViews key={current.id} id={current.id} name={current.name}
          changes={changes} api={api} views={views} path={place.section==="view" ? place.path : undefined}/>
      : <Chat key={`${place.agent}:${thread ?? ""}:${position ?? ""}`} api={api} workspace={workspace} changes={changes} id={current?.id ?? ""} position={position}
          scope={current ? "agent" : "personal"} initialThread={thread} configureChat={configureChat} agent={current} obscured={obscured}
          visitInbox={current ? () => visit({page:"ai",agent:current.id,section:"inbox"}) : undefined}
          resolveThread={resolveThread} visitThread={(id,match) => visit({page: "ai", agent: current?.id, thread: id, position:match})}/>}
  </div>
  {overlay && <button type="button" className="agent-panel-backdrop" tabIndex={-1} onClick={overlay.toggle}
    aria-label={translate("Bot パネルを閉じる")}/>}
  {current && dock?.kind==="agent" && <AgentDock settings={settings} key={current.id} dock={dock} api={api} changes={changes} agent={current}
    visit={visit}/>}
  </ModelCatalog.Provider></ApprovalPanel.Provider>;
}
