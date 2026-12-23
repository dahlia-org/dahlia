import {useRef, type KeyboardEvent, type PointerEvent} from "react";
import {translate} from "../language";
import {adjustFrame,drawFrame,type Handle,type PixelFrame,type Point,type Size} from "./crop-geometry";

const labels={"top-left":"左上の角","top-right":"右上の角","bottom-left":"左下の角","bottom-right":"右下の角",move:"選択範囲を移動"} as const;
const handles=Object.keys(labels) as Handle[];
type Drag={pointer:number; handle:Handle | "draw"; start:Point; frame:PixelFrame};
type Props={size:Size; frame:PixelFrame; valid:boolean; entire:boolean; change:(frame:PixelFrame)=>void};

function point(event:PointerEvent<HTMLDivElement>,size:Size) {
  const bounds=event.currentTarget.getBoundingClientRect();
  return {x:Math.round((event.clientX-bounds.left)*size.width/bounds.width),
    y:Math.round((event.clientY-bounds.top)*size.height/bounds.height)};
}

export function CropSelection({size,frame,valid,entire,change}:Props) {
  const drag=useRef<Drag|undefined>(undefined);
  function begin(event:PointerEvent<HTMLDivElement>) {
    if (!event.isPrimary || event.button!==0) return;
    const button=(event.target as HTMLElement).closest<HTMLButtonElement>("[data-handle]");
    const handle=button?.dataset.handle as Handle|undefined;
    const drawing=!handle || handle==="move" && (entire || event.shiftKey);
    drag.current={pointer:event.pointerId,handle:drawing ? "draw" : handle,start:point(event,size),frame};
    event.currentTarget.setPointerCapture(event.pointerId);
    button?.focus({preventScroll:true});
  }
  function move(event:PointerEvent<HTMLDivElement>) {
    const current=drag.current;
    if (!current || current.pointer!==event.pointerId) return;
    const {start,handle,frame:initial}=current;
    const end=point(event,size);
    if (handle==="draw") {
      if (Math.abs(end.x-start.x)<2 || Math.abs(end.y-start.y)<2) change(initial);
      else change(drawFrame(start,end,size));
    } else change(adjustFrame(initial,handle,{x:end.x-start.x,y:end.y-start.y},size));
  }
  function nudge(event:KeyboardEvent,handle:Handle) {
    if (event.altKey || event.metaKey || event.ctrlKey || event.nativeEvent.isComposing) return;
    const step=event.shiftKey ? 10 : 1;
    const horizontal=event.key==="ArrowLeft" ? -step : event.key==="ArrowRight" ? step : 0;
    const vertical=event.key==="ArrowUp" ? -step : event.key==="ArrowDown" ? step : 0;
    if (!horizontal && !vertical) return;
    event.preventDefault();
    change(adjustFrame(frame,handle,{x:horizontal,y:vertical},size));
  }
  const inset=`${frame.top/size.height*100}% ${(1-frame.right/size.width)*100}% ${(1-frame.bottom/size.height)*100}% ${frame.left/size.width*100}%`;
  return <div className="crop-selection" onPointerDown={begin} onPointerMove={move}
    onLostPointerCapture={()=>{drag.current=undefined;}}
    onPointerCancel={()=>{if (drag.current) change(drag.current.frame); drag.current=undefined;}}>
    {valid && <div className="crop-bounds" style={{inset}} data-entire={entire}>
      {handles.map(handle=><button key={handle} type="button" data-handle={handle} aria-label={translate(labels[handle])}
        aria-keyshortcuts="ArrowLeft ArrowRight ArrowUp ArrowDown" onKeyDown={event=>nudge(event,handle)}/>)}
    </div>}
  </div>;
}
