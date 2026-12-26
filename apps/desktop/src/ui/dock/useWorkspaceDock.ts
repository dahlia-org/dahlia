import { useLayoutEffect, useRef, useState } from "react";
import { dockLayout, dockWidth, type DockKind } from "./layout";
import { pendingDockEdit } from "./pending-edit";

export type WorkspaceDock={kind:DockKind;available:number;overlay:boolean;open:boolean;toggle:()=>void};

export function agentOverlay(dock:WorkspaceDock | undefined, hasAgent:boolean) {
  return hasAgent && dock?.kind==="agent" && dock.open && dock.overlay ? dock : undefined;
}

export function useWorkspaceDock(kind:DockKind | undefined, agentId?:string) {
  const split=useRef<HTMLDivElement>(null);
  const previousFocus=useRef<HTMLElement | null>(null);
  const [available,measure]=useState(0);
  const [chat,setChat]=useState(false);
  const [openAgent,setOpenAgent]=useState<string>();
  if (openAgent && (kind!=="agent" || agentId!==openAgent)) setOpenAgent(undefined);
  useLayoutEffect(()=>{
    const container=split.current!;
    measure(container.clientWidth);
    const observer=new ResizeObserver(([entry])=>measure(entry.contentRect.width));
    observer.observe(container);
    return ()=>observer.disconnect();
  },[]);
  const {overlay}=dockLayout(available,dockWidth.preferred);
  const open=kind==="agent" ? !!agentId && openAgent===agentId : chat;
  useLayoutEffect(()=>{
    if (open && kind==="agent") return;
    const target=previousFocus.current;
    previousFocus.current=null;
    if (kind==="agent" && target?.isConnected) target.focus({preventScroll:true});
  },[kind,open]);
  function toggle() {
    if (kind==="agent") {
      if (open && pendingDockEdit()) return;
      if (!open) {
        const active=document.activeElement;
        previousFocus.current=active instanceof HTMLElement && (split.current?.contains(active) || active.closest(".agent-heading"))
          ? active : document.querySelector(".dock-toggle");
      } else if (!overlay) previousFocus.current=null;
      setOpenAgent(open ? undefined : agentId);
    }
    if (kind==="chat") setChat(!open);
  }
  const dock:WorkspaceDock | undefined=kind && {kind,available,overlay,open,toggle};
  return {split,dock};
}
