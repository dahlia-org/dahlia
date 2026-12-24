import { useId, useRef, type KeyboardEvent, type ReactNode } from "react";
import { Ellipsis, Pencil, Settings2, Trash2 } from "lucide-react";
import type { AgentIdentity } from "../../contract/assistant";
import { translate } from "../language";
import { useAgentDirectory } from "./AgentDirectory";

type Props={agent:AgentIdentity;children:ReactNode};

export function AgentRowActions({agent,children}:Props) {
  const {edit,showAgentSettings}=useAgentDirectory();
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const menu=useRef<HTMLDivElement>(null);
  const origin=useRef<HTMLElement>(null);
  const label=translate("{0} の操作",agent.name);
  function open(source:HTMLElement,pointer?:{clientX:number;clientY:number}) {
    origin.current=source;
    const element=menu.current!;
    const anchor=trigger.current!.getBoundingClientRect();
    element.showPopover();
    const left=pointer?.clientX ?? anchor.left;
    const top=pointer?.clientY ?? anchor.bottom+3;
    element.style.left=`${Math.max(6,Math.min(left,innerWidth-element.offsetWidth-6))}px`;
    element.style.top=`${Math.max(6,Math.min(top,innerHeight-element.offsetHeight-6))}px`;
    element.querySelector("button")?.focus({preventScroll:true});
  }
  function close() {
    menu.current?.hidePopover();
    origin.current?.focus({preventScroll:true});
  }
  function navigate(event:KeyboardEvent<HTMLDivElement>) {
    if (event.nativeEvent.isComposing) return;
    if (event.key==="Tab") {close();return;}
    if (!["Escape","ArrowUp","ArrowDown","Home","End"].includes(event.key)) return;
    event.preventDefault();
    event.stopPropagation();
    if (event.key==="Escape") return close();
    const buttons=Array.from(event.currentTarget.querySelectorAll("button"));
    const index=buttons.indexOf(document.activeElement as HTMLButtonElement);
    const next=event.key==="Home" ? 0 : event.key==="End" ? buttons.length-1 : index+(event.key==="ArrowUp" ? -1 : 1);
    buttons[(next+buttons.length)%buttons.length]?.focus();
  }
  function choose(action:"identity"|"remove") {
    close();
    edit({agent:agent.id,action,focus:"agent.name"});
  }
  return <div className="agent-sidebar-row" onContextMenu={event=>{
    event.preventDefault();
    const source=(event.target as Element).closest("button") ?? trigger.current!;
    open(source,event.clientX || event.clientY ? event : undefined);
  }} onKeyDown={event=>{
    if (event.key!=="ContextMenu" && !(event.shiftKey && event.key==="F10")) return;
    event.preventDefault();
    open(event.target as HTMLElement);
  }}>
    {children}
    <button type="button" className="icon" ref={trigger} aria-label={label} aria-haspopup="menu"
      popoverTarget={id} onClick={event=>{
        event.preventDefault();
        if (menu.current?.matches(":popover-open")) close();
        else open(event.currentTarget);
      }}><Ellipsis/></button>
    <div ref={menu} id={id} popover="auto" className="agent-row-menu" role="menu" aria-label={label} onKeyDown={navigate}>
      <button type="button" role="menuitem" tabIndex={-1} onClick={()=>choose("identity")}><Pencil/>{translate("名前とアイコンを変更")}</button>
      <button type="button" role="menuitem" tabIndex={-1} onClick={()=>{close();showAgentSettings(agent.id);}}><Settings2/>{translate("Agent の設定")}</button>
      <button type="button" role="menuitem" tabIndex={-1} onClick={()=>choose("remove")}><Trash2/>{translate("Agent を削除…")}</button>
    </div>
  </div>;
}
