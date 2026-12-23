import { useRef, type KeyboardEvent, type PointerEvent } from "react";
import { translate } from "../language";
import { clampDockWidth, dockWidth, storeDockWidth, type DockKind } from "./layout";

type Props={kind:DockKind;width:number;maximum:number;resize:(width:number)=>void};

export function DockDivider({kind,width,maximum,resize}:Props) {
  const drag=useRef<{pointer:number;left:number;width:number}>(undefined);
  function reset() {
    resize(dockWidth.preferred);
    storeDockWidth(kind,dockWidth.preferred);
  }
  function commit(next:number) {
    const value=clampDockWidth(next,maximum);
    resize(value);
    storeDockWidth(kind,value);
  }
  function move(event:PointerEvent<HTMLDivElement>,end=false) {
    const start=drag.current;
    if (!start || event.pointerId!==start.pointer) return;
    const next=clampDockWidth(start.width+start.left-event.clientX,maximum);
    if (end) {drag.current=undefined;commit(next);}
    else resize(next);
  }
  function keyDown(event:KeyboardEvent<HTMLDivElement>) {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    const step=event.shiftKey ? 40 : 10;
    switch (event.key) {
      case "ArrowLeft": commit(width+step); break;
      case "ArrowRight": commit(width-step); break;
      case "Home": commit(dockWidth.minimum); break;
      case "End": commit(maximum); break;
      case "Enter": reset(); break;
      default: return;
    }
    event.preventDefault();
  }
  return <div role="separator" className="dock-divider" aria-label={kind==="chat" ? translate("チャットの幅") : translate("Agent パネルの幅")} aria-orientation="vertical"
    aria-valuemin={dockWidth.minimum} aria-valuemax={maximum} aria-valuenow={width} aria-controls={`${kind}-dock`} tabIndex={0}
    aria-description={translate("ドラッグで幅を変更、ダブルクリックで標準に戻す")} onKeyDown={keyDown} onDoubleClick={reset}
    onPointerDown={event=>{
      if (drag.current || event.button!==0 || !event.isPrimary) return;
      event.currentTarget.setPointerCapture(event.pointerId);
      drag.current={pointer:event.pointerId,left:event.clientX,width};
    }} onPointerMove={event=>move(event)} onPointerUp={event=>move(event,true)}
    onLostPointerCapture={event=>{
      if (drag.current?.pointer===event.pointerId) {resize(drag.current.width);drag.current=undefined;}
    }}/>;
}
