import { translate } from "./language";
import { useEffect, useEffectEvent } from "react";
import { ArrowLeft, ArrowRight, PanelLeftClose, PanelLeftOpen, Search } from "lucide-react";
import type { API } from "../contract/api";
import type { WorkspaceNavigation } from "./workspace-navigation";

type Props = {
  navigation: Pick<WorkspaceNavigation, "place" | "state" | "navigate" | "projects" | "visit" | "sidebar" |
    "toggleSidebar" | "history" | "travel" | "focusSearch" | "dock">;
  changes: EventTarget;
  openSettings: () => void;
  quickRecord?: () => void;
  capture?: (id: string) => void;
  report: (message: string) => void;
};

export function WindowNavigation({navigation, changes, openSettings, quickRecord, capture, report}: Props) {
  const {sidebar, toggleSidebar, history, travel, focusSearch, visit, projects, navigate, place, state} = navigation;
  const viewing = place.page === "meeting";
  const {meeting, job} = state ?? {};
  const open = useEffectEvent((event: Event) => {
    if (document.querySelector("dialog[open]")) {
      report(translate("ダイアログを閉じてから再度お試しください。"));
      return;
    }
    const {id, start} = (event as CustomEvent<API["webview"]["messages"]["openMeeting"]>).detail;
    void navigate(id, start);
  });
  const shortcut = useEffectEvent((event: KeyboardEvent) => {
    if (event.defaultPrevented || event.isComposing || event.repeat || document.querySelector("dialog[open]")) return;
    const key = event.key.toLowerCase();
    const dock=navigation.dock;
    if (key==="escape" && dock?.kind==="agent" && dock.open && dock.overlay) {
      const active=document.activeElement;
      if (event.keyCode===229 || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey ||
        !active?.closest(".agent-dock,.dock-toggle") || active.closest("input,textarea,select,[contenteditable]") ||
        document.querySelector(":popover-open")) return;
      dock.toggle();
    }
    else if (event.ctrlKey && key === "0") void visit({page:"home"});
    else if (event.ctrlKey && key === "3") void visit({page: "ai"});
    else if (event.ctrlKey && key === "2") void projects();
    else if (event.ctrlKey && key === "1") void navigate(meeting?.id);
    else if (!event.metaKey) return;
    else if (key === "[") travel("back");
    else if (key === "]") travel("forward");
    else if (key === ",") openSettings();
    else if (key === "b" && event.shiftKey) {
      if (!navigation.dock) return;
      navigation.dock.toggle();
    }
    else if (key === "b") toggleSidebar();
    else if (viewing && /^[1-6]$/.test(key)) document.querySelector<HTMLElement>(`.tabs [role=tab][aria-keyshortcuts="Meta+${key}"]`)?.focus();
    else if (key === "n" && !event.shiftKey && !event.altKey && !event.ctrlKey && event.keyCode!==229) void navigate();
    else if (key === "f") focusSearch();
    else if (key === "r" && event.shiftKey) {
      if (quickRecord) quickRecord();
      else document.getElementById("action")?.click();
    } else if (key === "s" && event.shiftKey) {
      if (job?.phase === "recording") capture?.(job.meeting);
      else if (viewing && meeting) capture?.(meeting.id);
    } else return;
    event.preventDefault();
  });

  useEffect(() => {
    window.addEventListener("keydown", shortcut);
    changes.addEventListener("openMeeting", open);
    return () => {
      window.removeEventListener("keydown", shortcut);
      changes.removeEventListener("openMeeting", open);
    };
  }, [changes]);

  const SidebarIcon=sidebar ? PanelLeftClose : PanelLeftOpen;
  return <div className="window-navigation electrobun-webkit-app-region-no-drag" role="group" aria-label={translate("ナビゲーション")}>
    <button aria-expanded={sidebar} aria-description={translate("サイドバーの表示切り替え (⌘B)")}
      aria-label={sidebar ? translate("サイドバーを閉じる") : translate("サイドバーを開く")} onClick={toggleSidebar}><SidebarIcon/></button>
    <button aria-haspopup="dialog" aria-label={translate("検索")} aria-description={translate("全文検索 (⌘F)")} onClick={focusSearch}><Search/></button>
    <button aria-label={translate("戻る")} aria-description={translate("戻る (⌘[)")} disabled={!history.back.length} onClick={() => travel("back")}><ArrowLeft/></button>
    <button aria-label={translate("進む")} aria-description={translate("進む (⌘])")} disabled={!history.forward.length} onClick={() => travel("forward")}><ArrowRight/></button>
  </div>;
}
