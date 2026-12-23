import { useEffect } from "react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { AgentDestination } from "../../contract/setting-navigation";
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
import { Schedules } from "./Schedules";
import { EventTimeline } from "./EventTimeline";

type Props = {
  api: Client; changes: EventTarget; workspace: string; configureChat?: () => void;
  place: AgentPlace; visit: (place: AgentPlace) => void;
  editAgent?:AgentDestination; handled:()=>void; dock?:WorkspaceDock;
  resolveThread: (thread: string) => void;
};

export function Agents({api, changes, workspace, configureChat, place, visit, resolveThread,editAgent,handled,dock}: Props) {
  const {agents, error, retry, edit:setEditor} = useAgentDirectory();
  const current = agents?.find(agent => agent.id === place.agent);
  useEffect(()=>{
    if (!editAgent || !agents && !error) return;
    if (current?.id===editAgent.agent) setEditor({agent:current,focus:editAgent.focus});
    handled();
  },[editAgent,agents,error,current,setEditor,handled]);
  const views=useAgentViews(api,place,visit);
  const edit = (agent?: Agent) => setEditor(agent ? {agent} : {create:"blank"});
  const settings = () => edit(current);
  const thread = "thread" in place ? place.thread : undefined;
  const position = "position" in place ? place.position : undefined;
  const missing = place.agent && !current;
  const obscured=!!current && dock?.kind==="agent" && dock.open && dock.overlay;
  return <><div className="panel agents" inert={obscured}>
    {error && <div className="actions" role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>}
    <AgentHeading key={`heading:${place.agent ?? "personal"}`} current={current} place={place} visit={visit} views={views} edit={edit}/>
    {views.failure && <div className="actions" role="alert">{views.failure}<button onClick={views.dismiss}>{translate("閉じる")}</button></div>}
    {views.editing && <AgentViewEditor initial={views.editing.initial} save={views.save} close={views.close}/>}
    {missing ? <p className="empty">{agents ? translate("Agent が見つかりません。") : translate("読み込み中…")}</p>
      : place.section === "inbox" ? <Inbox key={`${place.agent}:${place.filter}:${place.before}`} api={api} changes={changes}
          agents={agents ?? []} current={current} place={place} visit={visit} settings={settings}/>
      : place.section === "events" && current ? <EventTimeline key={`${current.id}:${place.filter}:${place.before}`}
          api={api} changes={changes} agent={current} place={place} visit={visit}/>
      : place.section === "schedules" && current ? <Schedules key={current.id} api={api} changes={changes} agent={current}
          settings={kind=>setEditor({agent:current,focus:`agent.${kind}Model`})} visit={visit}/>
      : (place.section === "views" || place.section === "view") && current ? <AgentViews key={current.id} id={current.id} name={current.name}
          changes={changes} api={api} views={views} path={place.section==="view" ? place.path : undefined}/>
      : <Chat key={`${place.agent}:${thread ?? ""}:${position ?? ""}`} api={api} workspace={workspace} changes={changes} id={current?.id ?? ""} position={position}
          scope={current ? "agent" : "personal"} initialThread={thread} configureChat={configureChat} agent={current} obscured={obscured}
          visitInbox={current ? () => visit({page:"ai",agent:current.id,section:"inbox"}) : undefined}
          resolveThread={resolveThread} visitThread={(id,match) => visit({page: "ai", agent: current?.id, thread: id, position:match})}/>}
  </div>
  {obscured && <button type="button" className="agent-panel-backdrop" tabIndex={-1} onClick={dock.toggle}
    aria-label={translate("Agent パネルを閉じる")}/>}
  {current && dock?.kind==="agent" && <AgentDock key={current.id} dock={dock} api={api} changes={changes} agent={current}
    visit={visit}/>}
  </>;
}
