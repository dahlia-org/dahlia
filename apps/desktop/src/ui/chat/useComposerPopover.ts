import { useEffect, useId, useRef, type KeyboardEvent, type ToggleEvent } from "react";

const controls = "button:enabled,select:enabled,input[type=checkbox]:enabled,input[type=range]:enabled";

export function useComposerPopover(initial=controls,align:"start"|"end"="start",side:"above"|"auto"="above") {
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const panel=useRef<HTMLDivElement>(null);
  const cleanup=useRef<()=>void>(undefined);
  useEffect(()=>()=>cleanup.current?.(),[]);

  function close() {
    panel.current?.hidePopover();
    trigger.current?.focus({preventScroll:true});
  }
  function onToggle(event:ToggleEvent<HTMLDivElement>) {
    cleanup.current?.();
    const button=trigger.current, popup=event.currentTarget;
    if (!button || event.newState!=="open") return;
    const position=()=>{
      const rect=button.getBoundingClientRect();
      const left=align==="end" ? rect.right-popup.offsetWidth : rect.left;
      popup.style.left=`${Math.max(12,Math.min(left,innerWidth-popup.offsetWidth-12))}px`;
      const below=side==="auto" && innerHeight-rect.bottom>rect.top;
      const space=below ? innerHeight-rect.bottom : rect.top;
      popup.style.setProperty("--popover-space",`${Math.max(0,space-19)}px`);
      popup.style.top=`${below ? rect.bottom+7 : Math.max(12,rect.top-popup.offsetHeight-7)}px`;
    };
    const observer=new ResizeObserver(position);
    observer.observe(popup);
    observer.observe(button);
    window.addEventListener("resize",position);
    window.addEventListener("scroll",position,true);
    cleanup.current=()=>{
      observer.disconnect();
      window.removeEventListener("resize",position);
      window.removeEventListener("scroll",position,true);
    };
    position();
    popup.querySelector<HTMLElement>(initial)?.focus({preventScroll:true});
  }
  function onKeyDown(event:KeyboardEvent<HTMLDivElement>) {
    if (event.defaultPrevented || event.nativeEvent.isComposing) return;
    if (event.key==="Escape") {
      event.preventDefault();
      event.stopPropagation();
      close();
      return;
    }
    if (event.target instanceof HTMLSelectElement || event.target instanceof HTMLInputElement && event.target.type!=="checkbox") return;
    const items=Array.from(event.currentTarget.querySelectorAll<HTMLElement>(controls));
    const index=items.indexOf(document.activeElement as HTMLElement);
    const next=event.key==="ArrowDown" ? index+1 : event.key==="ArrowUp" ? index-1 :
      event.key==="Home" ? 0 : event.key==="End" ? items.length-1 : undefined;
    if (next===undefined) return;
    event.preventDefault();
    items[(next+items.length)%items.length]?.focus();
  }
  return {button:{ref:trigger,popoverTarget:id},popup:{ref:panel,popover:"auto",id,role:"group",onToggle,onKeyDown},close} as const;
}
