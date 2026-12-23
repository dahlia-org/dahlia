import { useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { PanelRightClose, PanelRightOpen } from "lucide-react";
import { translate } from "../language";
import { DockDivider } from "./DockDivider";
import { dockLayout, readDockWidth } from "./layout";
import type { WorkspaceDock } from "./useWorkspaceDock";
import "./side-dock.css";

export function DockToggle({dock:{kind,open,toggle}}:{dock:WorkspaceDock}) {
  const Icon=open ? PanelRightClose : PanelRightOpen;
  const label=kind==="agent" ? open ? translate("Agent パネルを閉じる") : translate("Agent パネルを開く")
    : open ? translate("チャットパネルを閉じる") : translate("チャットパネルを開く");
  return <button type="button" className="dock-toggle electrobun-webkit-app-region-no-drag" onClick={toggle}
    aria-expanded={open} aria-controls={open ? `${kind}-dock` : undefined} aria-label={label}
    aria-keyshortcuts="Meta+Shift+B" aria-description={`${label} (⇧⌘B)`}><Icon/></button>;
}

export function SideDock({dock:{kind,available},label,children}:{dock:WorkspaceDock;label:string;children:ReactNode}) {
  const [preferred,resize]=useState(()=>readDockWidth(kind));
  const {overlay,width,maximum}=dockLayout(available,preferred);
  const panel=useRef<HTMLElement>(null);
  useLayoutEffect(()=>{
    if (kind!=="agent" || overlay) return;
    const main=panel.current?.closest("main");
    main?.style.setProperty("--agent-panel-width",width+"px");
    return ()=>{main?.style.removeProperty("--agent-panel-width");};
  },[kind,overlay,width]);
  return <section ref={panel} id={`${kind}-dock`} className={`side-dock ${kind}-dock`} role="complementary" aria-label={label}
    style={{width}} data-overlay={overlay || undefined}>
    {!overlay && <DockDivider kind={kind} width={width} maximum={maximum} resize={resize}/>}
    {children}
  </section>;
}
