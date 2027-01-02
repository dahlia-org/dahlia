import { createTranslator } from "./language";

const minimum=240, maximum=420, key="sidebar-width";

const clamp=(width:number)=>Math.max(minimum,Math.min(maximum,Math.round(width)));
const shell=(element:Element)=>element.closest<HTMLElement>(".shell");

export function SidebarDivider() {
  const t=createTranslator();
  let drag:{pointer:number;left:number;width:number}|undefined;
  const restore=(divider:HTMLDivElement)=>queueMicrotask(()=>{
    if (!divider.isConnected) return;
    let stored:string|null=null;
    try {stored=localStorage.getItem(key);} catch {}
    if (stored && Number.isFinite(Number(stored))) apply(divider,Number(stored));
    else divider.setAttribute("aria-valuenow",String(Math.round(width(divider))));
  });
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
  function move(event:PointerEvent & {currentTarget:HTMLDivElement},end=false) {
    const start=drag;
    if (!start || event.pointerId!==start.pointer) return;
    if (end) drag=undefined;
    apply(event.currentTarget,start.width+event.clientX-start.left,end);
  }
  function keyDown(event:KeyboardEvent & {currentTarget:HTMLDivElement}) {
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
  return <div ref={restore} role="separator" class="sidebar-divider" aria-label={t("サイドバーの幅")} aria-orientation="vertical"
    aria-valuemin={minimum} aria-valuemax={maximum} tabindex={0}
    aria-description={t("ドラッグで幅を変更、ダブルクリックで標準に戻す")} onKeyDown={keyDown} onDblClick={event=>reset(event.currentTarget)}
    onPointerDown={event=>{
      if (drag || event.button!==0 || !event.isPrimary) return;
      event.currentTarget.setPointerCapture(event.pointerId);
      drag={pointer:event.pointerId,left:event.clientX,width:width(event.currentTarget)};
    }} onPointerMove={event=>move(event)} onPointerUp={event=>move(event,true)}
    onLostPointerCapture={event=>{
      if (drag?.pointer!==event.pointerId) return;
      apply(event.currentTarget,drag.width);
      drag=undefined;
    }}/>;
}
