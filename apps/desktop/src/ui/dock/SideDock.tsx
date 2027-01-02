import { createEffect, createMemo, createSignal, Show } from "solid-js";
import type { JSX } from "@solidjs/web";
import { createTranslator } from "../language";
import { clampDockWidth, dockLayout, dockWidth, readDockWidth, storeDockWidth, type DockKind } from "./layout";
import "./side-dock.css";

export function SideDock(props:{kind:DockKind;label:string;children:JSX.Element;overlay?:(active:boolean)=>void}) {
  const {kind}=props;
  const [preferred,resize]=createSignal(readDockWidth(kind));
  const [available,measure]=createSignal(0);
  const layout=createMemo(()=>dockLayout(available(),preferred()));
  let panel!:HTMLElement;
  createEffect(()=>true,()=>{
    const split=panel.parentElement!;
    measure(split.clientWidth);
    const observer=new ResizeObserver(([entry])=>measure(entry.contentRect.width));
    observer.observe(split);
    return ()=>observer.disconnect();
  });
  createEffect(()=>layout().width,width=>{
    const main=panel.closest("main")!;
    main.style.setProperty("--side-dock-width",width+"px");
    return ()=>main.style.removeProperty("--side-dock-width");
  });
  createEffect(()=>layout().overlay,active=>{
    props.overlay?.(active);
    return ()=>props.overlay?.(false);
  });
  return <section ref={panel} id={kind+"-dock"} class={"side-dock "+kind+"-dock"} role="complementary" aria-label={props.label}
    style={{width:layout().width+"px"}} data-overlay={layout().overlay || undefined}>
    <Show when={!layout().overlay}><Divider kind={kind} width={layout().width} maximum={layout().maximum} resize={resize}/></Show>
    {props.children}
  </section>;
}

function Divider(props:{kind:DockKind;width:number;maximum:number;resize:(width:number)=>void}) {
  const t=createTranslator();
  let drag:{pointer:number;left:number;width:number}|undefined;
  function commit(width:number) {
    props.resize(width);
    storeDockWidth(props.kind,width);
  }
  function move(event:PointerEvent,end=false) {
    if (!drag || event.pointerId!==drag.pointer) return;
    const width=clampDockWidth(drag.width+drag.left-event.clientX,props.maximum);
    if (end) {drag=undefined;commit(width);}
    else props.resize(width);
  }
  function key(event:KeyboardEvent) {
    if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey || event.metaKey) return;
    const step=event.shiftKey ? 40 : 10;
    switch (event.key) {
      case "ArrowLeft": commit(clampDockWidth(props.width+step,props.maximum));break;
      case "ArrowRight": commit(clampDockWidth(props.width-step,props.maximum));break;
      case "Home": commit(dockWidth.minimum);break;
      case "End": commit(props.maximum);break;
      case "Enter": commit(dockWidth.preferred);break;
      default:return;
    }
    event.preventDefault();
  }
  return <div class="dock-divider" role="separator" tabindex={0} aria-label={t(props.kind==="chat" ? "チャットの幅" : "Bot パネルの幅")} aria-orientation="vertical"
    aria-valuemin={dockWidth.minimum} aria-valuemax={props.maximum} aria-valuenow={props.width} aria-controls={props.kind+"-dock"}
    aria-description={t("ドラッグで幅を変更、ダブルクリックで標準に戻す")} onKeyDown={key} onDblClick={()=>commit(dockWidth.preferred)}
    onPointerDown={event=>{
      if (drag || event.button!==0 || !event.isPrimary) return;
      event.currentTarget.setPointerCapture(event.pointerId);
      drag={pointer:event.pointerId,left:event.clientX,width:props.width};
    }} onPointerMove={event=>move(event)} onPointerUp={event=>move(event,true)}
    onLostPointerCapture={event=>{
      if (drag && event.pointerId===drag.pointer) {props.resize(drag.width);drag=undefined;}
    }}/>;
}
