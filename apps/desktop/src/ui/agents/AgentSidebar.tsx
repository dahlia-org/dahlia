import { CalendarClock, ChevronDown, Ellipsis, Inbox, Pencil, Plus, Settings2, Trash2 } from "@lucide/solid";
import { createSignal, For, Show } from "solid-js";
import type { Directory } from "./inbox-query";
import { createTranslator } from "../language";
import { Popover } from "../../../lib/components/ui/popover";
import type { AgentEditorTarget } from "./AgentDialog";
import { AgentAvatar } from "./AgentAvatar";
import "./agent-sidebar.css";

type Props={directory:Directory;inbox:boolean;showAutomations:()=>void;showInbox:()=>void;selected?:string;edit:(target:AgentEditorTarget)=>void;open:(id:string)=>void};

export function AgentSidebar(props:Props) {
  const t=createTranslator();
  const {roster,counts}=props.directory;
  roster.watch();counts.watch();
  const error=()=>roster.error() || counts.error();
  const [expanded,expand]=createSignal(true);
  function unread(count=0) {
    return count>0 && <span class="agent-count" aria-label={t("未読 {0} 件",count)}>{count}</span>;
  }
  function load() {
    if (roster.error()) roster.refresh();
    if (counts.error()) counts.refresh();
  }
  return (
    <section class="agent-sidebar" aria-label={t("すべての Bot")}>
      <button type="button" class="sidebar-inbox" aria-current={props.inbox && !props.selected ? "true":"false"} onClick={props.showInbox}>
        <Inbox/>{t("受信箱")}{unread(counts.data()?.total)}
      </button>
      <button type="button" class="sidebar-automations" onClick={props.showAutomations}><CalendarClock/>{t("オートメーション")}</button>
      <div class="agent-sidebar-heading">
        <button aria-expanded={expanded() ? "true":"false"} aria-controls="sidebar-agents" onClick={()=>expand(!expanded())}>
          {t("Bots")}<ChevronDown/>
        </button>
        <button type="button" class="icon" aria-label={t("Bot を作成")} onClick={()=>{expand(true);props.edit("new");}}><Plus/></button>
      </div>
      <div id="sidebar-agents" hidden={!expanded()}>
        <Show when={error()}><p role="alert">{error()} <button onClick={load}>{t("再試行")}</button></p></Show>
        <For each={roster.data() ?? []} keyed={agent=>agent.id}>{agent=>
          <div class="agent-sidebar-row" onContextMenu={event=>{
            event.preventDefault();event.currentTarget.querySelector<HTMLButtonElement>(".icon")?.click();
          }} onKeyDown={event=>{
            if (event.key==="ContextMenu" || event.shiftKey && event.key==="F10") {
              event.preventDefault();event.currentTarget.querySelector<HTMLButtonElement>(".icon")?.click();
            }
          }}>
            <button aria-current={props.selected===agent().id ? "true":"false"} onClick={()=>props.open(agent().id)}>
              <AgentAvatar agent={agent()}/><bdi class="truncate">{agent().name}</bdi>{unread(counts.data()?.byAgent[agent().id])}
            </button>
            <Popover menu label={t("{0} の操作",agent().name)} triggerClass="icon" trigger={<Ellipsis/>} class="agent-row-menu">
              {close=><>
                <button role="menuitem" tabindex={-1} onClick={()=>{close();props.edit({id:agent().id,action:"identity"});}}><Pencil/>{t("名前とアイコンを変更")}</button>
                <button role="menuitem" tabindex={-1} onClick={()=>{close();props.edit({id:agent().id,action:"settings"});}}><Settings2/>{t("Bot の設定")}</button>
                <button role="menuitem" tabindex={-1} onClick={()=>{close();props.edit({id:agent().id,action:"remove"});}}><Trash2/>{t("Bot を削除…")}</button>
              </>}
            </Popover>
          </div>}
        </For>
      </div>
    </section>
  );
}
