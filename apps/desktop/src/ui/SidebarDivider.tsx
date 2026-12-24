import { useRef, type KeyboardEvent, type PointerEvent } from "react";
import { translate } from "./language";

// Window navigation buttons sit over the sidebar up to x=222, so the minimum keeps them inside it.
const minimum=240, maximum=420, key="sidebar-width";

const clamp=(width:number)=>Math.max(minimum,Math.min(maximum,Math.round(width)));
const shell=(element:Element)=>element.closest<HTMLElement>(".shell");

export function restoreSidebarWidth(element:HTMLElement | null) {
  let stored:string | null=null;
  try {stored=localStorage.getItem(key);} catch {}
  if (!element) return;
  if (stored && Number.isFinite(Number(stored))) shell(element)?.style.setProperty("--sidebar-width",clamp(Number(stored))+"px");
  element.querySelector(".sidebar-divider")?.setAttribute("aria-valuenow",String(Math.round(element.getBoundingClientRect().width)));
}

export function SidebarDivider() {
  const drag=useRef<{pointer:number;left:number;width:number}>(undefined);
  const width=(element:Element)=>element.parentElement!.getBoundingClientRect().width;
  function apply(element:Element,next:number,store=false) {
    const value=clamp(next);
    shell(element)?.style.setProperty("--sidebar-width",value+"px");
    element.setAttribute("aria-valuenow",String(value));
    if (store) try {localStorage.setItem(key,String(value));} catch {}
  }
  function reset(element:Element) {
    shell(element)?.style.removeProperty("--sidebar-width");
    element.setAttribute("aria-valuenow",String(Math.round(width(element))));
    try {localStorage.removeItem(key);} catch {}
  }
  function move(event:PointerEvent<HTMLDivElement>,end=false) {
    const start=drag.current;
    if (!start || event.pointerId!==start.pointer) return;
    if (end) drag.current=undefined;
    apply(event.currentTarget,start.width+event.clientX-start.left,end);
  }
  function keyDown(event:KeyboardEvent<HTMLDivElement>) {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    const element=event.currentTarget, step=event.shiftKey ? 40 : 10, current=width(element);
    switch (event.key) {
      case "ArrowLeft": apply(element,current-step,true); break;
      case "ArrowRight": apply(element,current+step,true); break;
      case "Home": apply(element,minimum,true); break;
      case "End": apply(element,maximum,true); break;
      case "Enter": reset(element); break;
      default: return;
    }
    event.preventDefault();
  }
  return <div role="separator" className="sidebar-divider" aria-label={translate("サイドバーの幅")} aria-orientation="vertical"
    aria-valuemin={minimum} aria-valuemax={maximum} tabIndex={0}
    aria-description={translate("ドラッグで幅を変更、ダブルクリックで標準に戻す")} onKeyDown={keyDown} onDoubleClick={event=>reset(event.currentTarget)}
    onPointerDown={event=>{
      if (drag.current || event.button!==0 || !event.isPrimary) return;
      event.currentTarget.setPointerCapture(event.pointerId);
      drag.current={pointer:event.pointerId,left:event.clientX,width:width(event.currentTarget)};
    }} onPointerMove={event=>move(event)} onPointerUp={event=>move(event,true)}
    onLostPointerCapture={event=>{
      if (drag.current?.pointer!==event.pointerId) return;
      apply(event.currentTarget,drag.current.width);
      drag.current=undefined;
    }}/>;
}
