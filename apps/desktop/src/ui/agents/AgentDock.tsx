import { ChevronLeft, History, Settings2 } from "@lucide/solid";
import { createEffect, Show } from "solid-js";
import { SideDock } from "../dock/SideDock";
import { pendingDockEdit } from "../dock/pending-edit";
import { createTranslator } from "../language";
import { AgentDockSettings, detailLabel, type Detail } from "./AgentDockSettings";
import { EventTimeline } from "./EventTimeline";
import { Schedules } from "./Schedules";
import "./agent-dock.css";

const tabs=[["events","イベント履歴",History],["settings","設定",Settings2]] as const;
export type BotPage=typeof tabs[number][0]|Detail;
type Timeline=Parameters<typeof EventTimeline>[0];
type Props=Omit<Timeline,"settings"> & {
  api:Parameters<typeof AgentDockSettings>[0]["api"] & Parameters<typeof Schedules>[0]["api"] & Timeline["api"];
  id:string;roster:Parameters<typeof Schedules>[0]["roster"];page:BotPage;select:(page:BotPage)=>void;
  edit:(action:"settings"|"remove")=>void;overlay:(active:boolean)=>void;
};

export function AgentDock(props:Props) {
  const {id,api,changes,visit,openAgent,edit}=props;
  const t=createTranslator();
  const tab=()=>props.page==="events" ? "events" : "settings";
  function open(page:BotPage) {
    if (!pendingDockEdit()) props.select(page);
  }
  let content!:HTMLDivElement;
  let restore:Detail|undefined;
  function restoreFocus() {
    if (restore) document.querySelector<HTMLButtonElement>(`.agent-panel-settings [data-detail="${restore}"]`)?.focus();
    restore=undefined;
  }
  createEffect(()=>props.page,(page,previous)=>{
    content.scrollTop=0;
    if (document.querySelector("dialog[open]")) return;
    restore=undefined;
    if (page!=="settings" && page!=="events") content.querySelector<HTMLButtonElement>(".agent-settings-path button")?.focus();
    else if (previous && previous!=="events" && previous!=="settings" && page==="settings")
      restore=previous;
    else document.getElementById("agent-panel-"+page)?.focus();
  });
  return <SideDock kind="agent" label={t("{0} のパネル",props.agent.name)} overlay={props.overlay}>
    <div class="agent-panel-tabs" role="tablist" aria-label={t("Bot パネル")} onKeyDown={event=>{
      if (event.metaKey || event.altKey || event.ctrlKey || event.isComposing) return;
      const next=event.key==="Home" ? "events" : event.key==="End" ? "settings"
        : event.key==="ArrowRight" || event.key==="ArrowLeft" ? tab()==="events" ? "settings" : "events" : undefined;
      if (!next) return;
      event.preventDefault();
      open(next);
    }}>
      {tabs.map(([key,label,Icon])=><button type="button" id={"agent-panel-"+key} role="tab"
        aria-label={t(label)} aria-selected={tab()===key ? "true":"false"} aria-controls="agent-panel-content"
        tabindex={tab()===key ? 0:-1} onClick={()=>open(key)}>
        <Icon/>{tab()===key && <span class="truncate">{t(label)}</span>}
      </button>)}
    </div>
    <div ref={content} class="agent-panel-content" role="tabpanel" id="agent-panel-content" aria-labelledby={"agent-panel-"+tab()} tabindex={0}>
      <Show when={props.page} keyed>{page=><>
        {page!=="settings" && page!=="events" && <nav class="agent-settings-path" aria-label={t("Bot の設定")}>
          <button type="button" class="quiet" onClick={()=>open("settings")}><ChevronLeft/>{t("設定")}</button>
          <span aria-hidden="true">/</span><strong aria-current="page">{detailLabel(page)}</strong>
        </nav>}
        {page==="events" ? <EventTimeline api={api} changes={changes} agent={props.agent} visit={visit} openAgent={openAgent} settings={()=>open("schedules")}/>
          : page==="schedules" ? <Schedules api={api} changes={changes} roster={props.roster} id={id} visit={visit} settings={()=>edit("settings")}/>
          : <AgentDockSettings id={id} api={api} changes={changes} page={page} open={open} ready={restoreFocus} remove={()=>edit("remove")}/>}
      </>}</Show>
    </div>
  </SideDock>;
}
