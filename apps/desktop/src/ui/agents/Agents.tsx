import { useEffect, useRef } from "react";
import { createPortal } from "react-dom";
import type { Client } from "../../contract/api";
import type { AgentDestination } from "../../contract/setting-navigation";
import type { ThreadShelf } from "../chat/thread-shelf";
import { Chat } from "../Chat";
import type { WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentDock } from "./AgentDock";
import { AgentHeading } from "./AgentHeading";
import { AgentViews } from "./AgentViews";
import { AgentViewEditor } from "./AgentViewEditor";
import { useAgentViews } from "./useAgentViews";
import { Inbox } from "./Inbox";
type Props = {
  bar: HTMLDivElement|null;
  shelf?:ThreadShelf; api: Client; changes: EventTarget; workspace: string; configureChat?: () => void;
  place: AgentPlace; visit: (place: AgentPlace) => void;
  editAgent?:AgentDestination | {agent:string}; handled:()=>void; dock?:WorkspaceDock;
  resolveThread: (thread: string) => void;
};

export function Agents({bar,api,shelf, changes, workspace, configureChat, place, visit, resolveThread,editAgent,handled,dock}: Props) {
  const settings=useRef<()=>void>(null);
  const {agents, error, retry, edit:setEditor, showAgentSettings} = useAgentDirectory();
  const current = agents?.find(agent => agent.id === place.agent);
  useEffect(()=>{
    if (!editAgent || !agents) return;
    if (current?.id===editAgent.agent) {
      if ("focus" in editAgent) setEditor({agent:current,focus:editAgent.focus});
      else settings.current?.();
    }
    handled();
  },[editAgent,agents,current,setEditor,handled]);
  const views=useAgentViews(api,place,visit);
  const thread = "thread" in place ? place.thread : undefined;
  const position = "position" in place ? place.position : undefined;
  const missing = place.agent && !current;
  const panelOpen=!!current && dock?.kind==="agent" && dock.open;
  const obscured=panelOpen && dock.overlay;
  const heading=<AgentHeading key={place.agent} api={api} place={place} visit={visit} shelf={shelf}
    settings={()=>current && place.section==="inbox" ? showAgentSettings(current.id) : settings.current?.()}/>;
  return <><div className="panel agents" inert={obscured}>
    {bar ? createPortal(obscured ? null : heading,bar) : heading}
    {error && <div className="actions" role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>}
    {views.failure && <div className="actions" role="alert">{views.failure}<button onClick={views.dismiss}>{translate("閉じる")}</button></div>}
    {views.editing && <AgentViewEditor initial={views.editing.initial} save={views.save} close={views.close}/>}
    {missing ? <p className="empty">{agents ? translate("Agent が見つかりません。") : translate("読み込み中…")}</p>
      : place.section === "inbox" ? <Inbox key={`${place.agent}:${place.filter}:${place.before}`} api={api} changes={changes}
          agents={agents ?? []} current={current} settings={()=>current && setEditor({agent:current,focus:"agent.automation"})} place={place} visit={visit}/>
      : (place.section === "views" || place.section === "view") && current ? <AgentViews key={current.id} id={current.id} name={current.name}
          changes={changes} api={api} views={views} path={place.section==="view" ? place.path : undefined}/>
      : <Chat key={`${place.agent}:${thread ?? ""}:${position ?? ""}`} api={api} workspace={workspace} changes={changes} id={current?.id ?? ""} position={position}
          scope={current ? "agent" : "personal"} initialThread={thread} configureChat={configureChat} agent={current} obscured={obscured}
          visitInbox={current ? () => visit({page:"ai",agent:current.id,section:"inbox"}) : undefined}
          resolveThread={resolveThread} visitThread={(id,match) => visit({page: "ai", agent: current?.id, thread: id, position:match})}/>}
  </div>
  {obscured && <button type="button" className="agent-panel-backdrop" tabIndex={-1} onClick={dock.toggle}
    aria-label={translate("Agent パネルを閉じる")}/>}
  {current && dock?.kind==="agent" && <AgentDock settings={settings} key={current.id} dock={dock} api={api} changes={changes} agent={current}
    visit={visit}/>}
  </>;
}
