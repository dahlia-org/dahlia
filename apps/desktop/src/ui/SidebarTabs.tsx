import { CalendarDays, Folder, House, MessageCircle, Settings } from "lucide-react";
import type { KeyboardEvent } from "react";
import { translate } from "./language";
import type { SidebarTab } from "./navigation";

const tabs = [
  {id:"home", label:"ホーム", icon:House},
  {id:"meetings", label:"ミーティング", icon:CalendarDays},
  {id:"projects", label:"プロジェクト", icon:Folder},
  {id:"chat", label:"チャット", icon:MessageCircle},
] as const;

export function SidebarTabs({tab, choose}: {tab:SidebarTab; choose:(tab:SidebarTab)=>void}) {
  function move(event:KeyboardEvent<HTMLDivElement>) {
    if (event.metaKey || event.altKey || event.ctrlKey || event.nativeEvent.isComposing) return;
    const index = tabs.findIndex(item => item.id === tab);
    const last = tabs.length - 1;
    const next = event.key === "ArrowRight" ? (index + 1) % tabs.length : event.key === "ArrowLeft" ? (index + last) % tabs.length :
      event.key === "Home" ? 0 : event.key === "End" ? last : undefined;
    if (next === undefined) return;
    event.preventDefault();
    event.currentTarget.querySelectorAll("button")[next]?.focus();
    choose(tabs[next]!.id);
  }
  return <div className="sidebar-tabs" role="tablist" aria-label={translate("サイドバー")} onKeyDown={move}>
    {tabs.map(({id, label, icon:Icon}) => <button key={id} role="tab" id={`sidebar-${id}`} aria-controls="meeting-results"
      aria-selected={tab === id} tabIndex={tab === id ? 0 : -1} aria-label={translate(label)} onClick={() => choose(id)}>
      <Icon aria-hidden/>{tab === id && <span className="truncate">{translate(label)}</span>}
    </button>)}
  </div>;
}

export function SettingsButton({open}: {open:()=>void}) {
  return <button aria-label={translate("設定")} aria-description={translate("設定 (⌘,)")} className="icon electrobun-webkit-app-region-no-drag" onClick={open}>
    <Settings aria-hidden/>
  </button>;
}
