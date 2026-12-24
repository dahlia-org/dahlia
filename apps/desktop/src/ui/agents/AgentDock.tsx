import { useImperativeHandle, type Ref, useLayoutEffect, useRef, useState, type KeyboardEvent } from "react";
import { ChevronLeft, History, ListChecks, Settings2 } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { SideDock } from "../dock/SideDock";
import type { WorkspaceDock } from "../dock/useWorkspaceDock";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import type { SettingsNavigation } from "./AgentDockSettings";
import { AgentEditor } from "./AgentEditor";
import { useAgentDirectory } from "./AgentDirectory";
import { pendingDockEdit } from "../dock/pending-edit";
import { EventTimeline } from "./EventTimeline";
import { Schedules } from "./Schedules";
import { Unread } from "./Unread";
import { Inbox } from "./Inbox";
import "./agent-dock.css";

type Props={
  settings:Ref<()=>void>; api:Client; changes:EventTarget; agent:Agent; dock:WorkspaceDock;
  visit:(place:AgentPlace)=>void;
};
const tabs=[
  ["tasks","タスク",ListChecks], ["events","イベント履歴",History], ["settings","設定",Settings2],
] as const;
type Tab=typeof tabs[number][0];

function PanelTabs({active,select,overlay,count}:{count:number;active:Tab;select:(tab:Tab)=>void;overlay:boolean}) {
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
    {tabs.map(([key,label,Icon])=><button type="button" key={key} id={`agent-panel-${key}`} role="tab"
      aria-label={key==="tasks" && count ? translate(label)+" "+translate("未読 {0} 件",count) : translate(label)}
      aria-selected={active===key}
      aria-controls="agent-panel-content" tabIndex={active===key ? 0 : -1} onClick={event=>{
        event.currentTarget.focus({preventScroll:true});
        select(key);
      }}>
      <Icon aria-hidden/>{active===key && <span className="truncate">{translate(label)}</span>}{key==="tasks" && <Unread count={count}/>}
    </button>)}
  </div>;
}

export function AgentDock({api,settings,changes,agent,dock,visit}:Props) {
  const {counts,edit}=useAgentDirectory();
  const [active,select]=useState<Tab|"schedules"|SettingsNavigation["page"]>("tasks");
  const [tasks,setTasks]=useState<Extract<AgentPlace,{section:"inbox"}>>({page:"ai",agent:agent.id,section:"inbox"});
  const [events,setEvents]=useState<Extract<AgentPlace,{section:"events"}>>({page:"ai",agent:agent.id,section:"events"});
  useImperativeHandle(settings,()=>()=>{
    if (pendingDockEdit()) return;
    if (!dock.open) dock.toggle();
    select("settings");
    requestAnimationFrame(()=>document.getElementById("agent-panel-settings")?.focus());
  });
  const tab=active==="tasks" || active==="events" ? active : "settings";
  const detail=active===tab ? undefined : active;
  const previous=useRef(detail);
  useLayoutEffect(()=>{
    if (detail) document.querySelector<HTMLButtonElement>(".agent-settings-path button")?.focus();
    else if (active==="settings" && previous.current) document.querySelector<HTMLButtonElement>(`[data-detail="${previous.current}"]`)?.focus();
    previous.current=detail;
  },[active,detail]);
  function open(page:typeof active) {
    if (!pendingDockEdit()) select(page);
  }
  if (!dock.open) return null;
  function navigate(place:AgentPlace) {
    if (pendingDockEdit()) return;
    if (place.agent===agent.id && place.section==="inbox") {setTasks(place);select("tasks");}
    else if (place.agent===agent.id && place.section==="schedules") select("schedules");
    else if (place.agent===agent.id && place.section==="events") setEvents(place);
    else {if (dock.overlay) dock.toggle();visit(place);}
  }
  const place=active==="events" ? events : tasks;
  return <SideDock dock={dock} label={translate("{0} のパネル",agent.name)}>
    <PanelTabs count={counts.byAgent[agent.id] ?? 0} active={tab} select={open} overlay={dock.overlay}/>
    <div key={`${active}:${place.filter}:${place.before}`} className="agent-panel-content" role="tabpanel"
      id="agent-panel-content" aria-labelledby={`agent-panel-${tab}`} tabIndex={0}>
      {detail && <nav className="agent-settings-path" aria-label={translate("Agent の設定")}>
        <button type="button" className="quiet" onClick={()=>open("settings")}>
          <ChevronLeft aria-hidden/>{translate("設定")}
        </button>
        <span aria-hidden>/</span><strong aria-current="page">{detail==="schedules" ? translate("自動実行") : detail==="skills" ? translate("スキル") : detail==="tools" ? translate("エージェントのツール") : detail}</strong>
      </nav>}
      {active==="tasks" ? <Inbox current={agent} agents={[agent]} place={tasks} api={api} changes={changes}
        visit={navigate} settings={()=>select("settings")}/>
        : active==="events" ? <EventTimeline agent={agent} place={events} api={api} changes={changes} visit={navigate}/>
        : active==="schedules" ? <Schedules agent={agent} api={api} changes={changes} visit={navigate}
          settings={kind=>edit({agent,focus:`agent.${kind}Model`})}/>
        : <PanelEditor page={active} open={open} agent={agent} api={api} changes={changes}/>}
    </div>
  </SideDock>;
}

function PanelEditor({agent,api,changes,page,open}:Pick<Props,"agent"|"api"|"changes"> & SettingsNavigation) {
  const {edit}=useAgentDirectory();
  const [version,reset]=useState(0);
  const [draft,hold]=useState<Agent>();
  const initial=draft ?? agent;
  function finish() {
    hold(undefined);
    reset(value=>value+1);
  }
  return <AgentEditor key={version} api={api} changes={changes} initial={initial}
    close={finish} saved={()=>hold(undefined)} remove={()=>edit({agent:initial,action:"remove"})}
    panel={{hold,page,open}}/>;
}
