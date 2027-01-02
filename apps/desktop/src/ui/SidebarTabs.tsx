import { CalendarDays, Folder, MessageCircle } from "@lucide/solid";
import { createTranslator } from "./language";
import type { SidebarTab } from "./navigation";

const tabs = [
  {id:"meetings", label:"ミーティング", icon:CalendarDays},
  {id:"projects", label:"プロジェクト", icon:Folder},
  {id:"chat", label:"チャット", icon:MessageCircle},
] as const;

export function SidebarTabs(props: {tab:SidebarTab; choose:(tab:SidebarTab)=>void}) {
  const t=createTranslator();
  function move(event:KeyboardEvent & {currentTarget:HTMLDivElement}) {
    if (event.metaKey || event.altKey || event.ctrlKey || event.isComposing) return;
    const index = tabs.findIndex(item => item.id === props.tab);
    const last = tabs.length - 1;
    const next = event.key === "ArrowRight" ? (index + 1) % tabs.length : event.key === "ArrowLeft" ? (index + last) % tabs.length :
      event.key === "Home" ? 0 : event.key === "End" ? last : undefined;
    if (next === undefined) return;
    event.preventDefault();
    event.currentTarget.querySelectorAll("button")[next]?.focus();
    props.choose(tabs[next]!.id);
  }
  return <div class="sidebar-tabs" role="tablist" aria-label={t("サイドバー")} onKeyDown={move}>
    {tabs.map(({id, label, icon:Icon}) => <button role="tab" id={`sidebar-${id}`} aria-controls="meeting-results"
      aria-selected={props.tab === id ? "true" : "false"} tabindex={props.tab === id ? 0 : -1} aria-label={t(label)} onClick={() => props.choose(id)}>
      <Icon aria-hidden="true"/>{props.tab === id && <span class="truncate">{t(label)}</span>}
    </button>)}
  </div>;
}
