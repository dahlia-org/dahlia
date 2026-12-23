import { useLayoutEffect, useRef, useState, type KeyboardEvent } from "react";
import { History, ListChecks, Settings2 } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { SideDock } from "../dock/SideDock";
import type { WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { AgentEditor } from "./AgentEditor";
import { useAgentDirectory } from "./AgentDirectory";
import { pendingDockEdit } from "../dock/pending-edit";
import { EventTimeline } from "./EventTimeline";
import { Inbox } from "./Inbox";
import "./agent-dock.css";

type Props={
  api:Client; changes:EventTarget; agent:Agent; dock:WorkspaceDock;
  visit:(place:AgentPlace)=>void;
};
const tabs=[
  ["tasks","タスク",ListChecks], ["events","イベント履歴",History], ["settings","設定",Settings2],
] as const;
type Tab=typeof tabs[number][0];

function PanelTabs({active,select,overlay}:{active:Tab;select:(tab:Tab)=>void;overlay:boolean}) {
  const list=useRef<HTMLDivElement>(null);
  useLayoutEffect(()=>{
    if (overlay && !document.querySelector("dialog[open]")) list.current?.querySelector<HTMLButtonElement>('[aria-selected=true]')?.focus();
  },[overlay]);
  function navigate(event:KeyboardEvent<HTMLDivElement>) {
    if (event.metaKey || event.altKey || event.ctrlKey || event.nativeEvent.isComposing) return;
    const index=tabs.findIndex(([key])=>key===active);
    const next=event.key==="Home" ? 0 : event.key==="End" ? tabs.length-1
      : event.key==="ArrowRight" ? (index+1)%tabs.length : event.key==="ArrowLeft" ? (index+tabs.length-1)%tabs.length : undefined;
    if (next===undefined) return;
    event.preventDefault();
    if (pendingDockEdit()) return;
    select(tabs[next][0]);
    event.currentTarget.querySelectorAll<HTMLButtonElement>('[role="tab"]')[next].focus();
  }
  return <div ref={list} className="agent-panel-tabs" role="tablist" aria-label={translate("Agent パネル")} onKeyDown={navigate}>
    {tabs.map(([key,label,Icon])=><button type="button" key={key} id={`agent-panel-${key}`} role="tab" aria-selected={active===key}
      aria-controls="agent-panel-content" tabIndex={active===key ? 0 : -1} onClick={event=>{
        event.currentTarget.focus({preventScroll:true});
        select(key);
      }}>
      <Icon aria-hidden/>{translate(label)}
    </button>)}
  </div>;
}

export function AgentDock({api,changes,agent,dock,visit}:Props) {
  const [active,select]=useState<Tab>("tasks");
  const [tasks,setTasks]=useState<Extract<AgentPlace,{section:"inbox"}>>({page:"ai",agent:agent.id,section:"inbox"});
  const [events,setEvents]=useState<Extract<AgentPlace,{section:"events"}>>({page:"ai",agent:agent.id,section:"events"});
  if (!dock.open) return null;
  function navigate(place:AgentPlace) {
    if (place.agent===agent.id && place.section==="inbox") setTasks(place);
    else if (place.agent===agent.id && place.section==="events") setEvents(place);
    else visit(place);
  }
  const place=active==="events" ? events : tasks;
  return <SideDock dock={dock} label={translate("{0} のパネル",agent.name)}>
    <PanelTabs active={active} select={tab=>{if (!pendingDockEdit()) select(tab);}} overlay={dock.overlay}/>
    <div key={`${active}:${place.filter}:${place.before}`} className="agent-panel-content" role="tabpanel"
      id="agent-panel-content" aria-labelledby={`agent-panel-${active}`} tabIndex={0}>
      {active==="tasks" ? <Inbox tasksOnly current={agent} agents={[agent]} place={tasks} api={api} changes={changes}
        visit={navigate} settings={()=>select("settings")}/>
        : active==="events" ? <EventTimeline agent={agent} place={events} api={api} changes={changes} visit={navigate}/>
        : <PanelEditor agent={agent} api={api} changes={changes} visit={visit}/>}
    </div>
  </SideDock>;
}

function PanelEditor({agent,api,changes,visit}:Omit<Props,"dock">) {
  const {edit}=useAgentDirectory();
  const [version,reset]=useState(0);
  const [draft,hold]=useState<Agent>();
  const initial=draft ?? agent;
  function finish() {
    hold(undefined);
    reset(value=>value+1);
  }
  return <AgentEditor key={`${version}:${initial.revision}:${initial.workerApproval}`} api={api} changes={changes} initial={initial}
    close={finish} saved={finish} remove={()=>edit({agent:initial,action:"remove"})}
    panel={{hold,schedules:()=>visit({page:"ai",agent:agent.id,section:"schedules"})}}/>;
}
