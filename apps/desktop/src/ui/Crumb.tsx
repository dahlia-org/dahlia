import { useEffect, useId, useRef, useState, type ReactNode } from "react";
import { ChevronRight } from "lucide-react";

type Props={
  icon?:ReactNode; badge?:ReactNode; label?:string; title:string; triggerClass?:string; menuClass?:"agent-list"|"crumb-menu";
  navigate?:()=>void; nested?:boolean; current?:boolean;
  children:(close:()=>void)=>ReactNode;
};

export function Crumb({icon,badge,label,title,triggerClass="agent-crumb",menuClass="agent-list",navigate,nested,current,children}:Props) {
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const popup=useRef<HTMLDivElement>(null);
  const [expanded,expand]=useState(false);
  const timer=useRef<ReturnType<typeof setTimeout>>(undefined);
  const cancel=()=>clearTimeout(timer.current);
  useEffect(()=>cancel,[]);
  useEffect(()=>{
    if (!expanded) return;
    const dismiss=()=>popup.current?.hidePopover();
    window.addEventListener("resize",dismiss);
    return ()=>window.removeEventListener("resize",dismiss);
  },[expanded]);

  function close() {
    cancel();
    popup.current?.hidePopover();
    trigger.current?.focus({preventScroll:true});
  }
  function open() {
    cancel();
    const element=popup.current;
    if (!element || !trigger.current?.getClientRects().length) return;
    if (element.matches(":popover-open")) return;
    const anchor=trigger.current.getBoundingClientRect();
    element.showPopover();
    expand(true);
    const left=nested ? (anchor.right+element.offsetWidth+8<=innerWidth ? anchor.right+4 : anchor.left-element.offsetWidth-4) : anchor.left;
    const top=Math.max(8,nested ? anchor.top-6 : anchor.bottom+4);
    element.style.left=`${Math.max(8,Math.min(left,innerWidth-element.offsetWidth-8))}px`;
    element.style.top=`${top}px`;
    if (nested) {
      // Resolve the percentage against the menu itself, including after async rows load.
      element.style.translate=`0 min(0px, calc(${innerHeight-top-8}px - 100%))`;
    } else element.style.maxHeight=`${Math.max(80,Math.min(420,innerHeight-top-8))}px`;
  }
  return <div className={menuClass==="agent-list" ? "agent-switcher" : "crumb"} onPointerEnter={cancel}
    onPointerLeave={()=>{
      cancel();
      timer.current=setTimeout(()=>{
        if (!popup.current?.contains(document.activeElement)) popup.current?.hidePopover();
      },180);
    }} onBlur={event=>{
      if (event.relatedTarget && !event.currentTarget.contains(event.relatedTarget)) popup.current?.hidePopover();
  }} onKeyDown={event=>{
    if (event.defaultPrevented) return;
    if (event.nativeEvent.isComposing || event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.key==="Escape" && expanded) {event.preventDefault();event.stopPropagation();close();return;}
    if (nested && event.key==="ArrowLeft" && expanded) {event.preventDefault();close();return;}
    if (nested && !expanded && event.key!=="ArrowRight") return;
    if (!(nested && event.key==="ArrowRight") && !["ArrowDown","ArrowUp","Home","End"].includes(event.key)) return;
    if (!expanded && !event.key.startsWith("Arrow")) return;
    event.preventDefault();
    open();
    requestAnimationFrame(()=>{
      if (!popup.current?.matches(":popover-open")) return;
      const buttons=Array.from(popup.current.querySelectorAll<HTMLButtonElement>("button:enabled")).filter(button=>button.closest("[popover]")===popup.current);
      const index=buttons.indexOf(event.target as HTMLButtonElement);
      const last=buttons.length-1;
      const next=event.key==="Home" ? 0 : event.key==="End" ? last : event.key==="ArrowUp" ? (index<=0 ? last : index-1) : (index===last ? 0 : index+1);
      buttons[next]?.focus();
    });
  }}>
    <button type="button" ref={trigger} className={triggerClass+" electrobun-webkit-app-region-no-drag"} aria-current={current} aria-label={label ? undefined : title} aria-description={label ? title : undefined} aria-expanded={expanded} aria-controls={id}
      popoverTarget={id} onPointerEnter={event=>{
        cancel();
        if (event.pointerType==="mouse" && !expanded) timer.current=setTimeout(open,250);
      }} onClick={event=>{
        event.preventDefault();
        cancel();
        if (navigate) {popup.current?.hidePopover();navigate();return;}
        if (popup.current?.matches(":popover-open")) close();
        else open();
      }}>{icon}{label && <bdi className="truncate">{label}</bdi>}{badge}{nested && <ChevronRight aria-hidden/>}</button>
    <div id={id} ref={popup} popover="auto" className={menuClass+" rounded-xl border border-input bg-background text-foreground shadow-lg electrobun-webkit-app-region-no-drag"} role="group" aria-label={title}
      onClick={event=>{if ((event.target as Element).closest("button.row")) event.currentTarget.hidePopover();}}
      onToggle={event=>{if (event.target===event.currentTarget) expand(event.newState==="open");}}>
      {expanded && children(close)}
    </div>
  </div>;
}
