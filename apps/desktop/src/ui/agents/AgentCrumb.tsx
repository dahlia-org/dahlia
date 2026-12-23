import { useEffect, useId, useRef, useState, type ReactNode } from "react";
import { ChevronsUpDown } from "lucide-react";

type Props={
  className:string; label:string; title:string; onOpen?:()=>void; pressed?:boolean;
  children:(close:()=>void)=>ReactNode;
};

export function AgentCrumb({className,label,title,onOpen,pressed,children}:Props) {
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const popup=useRef<HTMLDivElement>(null);
  const [expanded,expand]=useState(false);
  useEffect(()=>{
    if (!expanded) return;
    const dismiss=()=>popup.current?.hidePopover();
    window.addEventListener("resize",dismiss);
    return ()=>window.removeEventListener("resize",dismiss);
  },[expanded]);

  function close() {
    popup.current?.hidePopover();
    trigger.current?.focus({preventScroll:true});
  }
  function open() {
    const element=popup.current!;
    if (element.matches(":popover-open")) return;
    const anchor=trigger.current!.getBoundingClientRect();
    element.showPopover();
    expand(true);
    element.style.left=`${Math.max(8,Math.min(anchor.left,innerWidth-element.offsetWidth-8))}px`;
    element.style.top=`${anchor.bottom+3}px`;
    element.style.maxHeight=`${Math.max(80,innerHeight-anchor.bottom-16)}px`;
    onOpen?.();
  }
  return <div className="agent-switcher" onBlur={event=>{
    if (event.relatedTarget && !event.currentTarget.contains(event.relatedTarget)) popup.current?.hidePopover();
  }} onKeyDown={event=>{
    if (event.nativeEvent.isComposing || event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.key==="Escape" && expanded) {event.preventDefault();event.stopPropagation();close();return;}
    if (!["ArrowDown","ArrowUp","Home","End"].includes(event.key)) return;
    if (!expanded && !event.key.startsWith("Arrow")) return;
    event.preventDefault();
    open();
    requestAnimationFrame(()=>{
      if (!popup.current?.matches(":popover-open")) return;
      const buttons=Array.from(popup.current.querySelectorAll<HTMLButtonElement>("button:enabled"));
      const index=buttons.indexOf(event.target as HTMLButtonElement);
      const last=buttons.length-1;
      const next=event.key==="Home" ? 0 : event.key==="End" ? last : event.key==="ArrowUp" ? (index<=0 ? last : index-1) : (index===last ? 0 : index+1);
      buttons[next]?.focus();
    });
  }}>
    <button type="button" ref={trigger} className={className} aria-description={title} aria-pressed={pressed} aria-expanded={expanded} aria-controls={id}
      popoverTarget={id} onClick={event=>{
        event.preventDefault();
        if (popup.current?.matches(":popover-open")) close();
        else open();
      }}><span>{label}</span><ChevronsUpDown aria-hidden/></button>
    <div id={id} ref={popup} popover="auto" className="agent-list" role="group" aria-label={title}
      onToggle={event=>expand(event.newState==="open")}>
      {expanded && children(close)}
    </div>
  </div>;
}
