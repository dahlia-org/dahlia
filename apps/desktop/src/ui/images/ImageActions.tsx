import {useRef,type MouseEvent,type ReactNode} from "react";
import {Copy,Crop,Download,Link2,Ellipsis,ScanText} from "lucide-react";
import {translate} from "../language";

type Props={children:ReactNode; disabled:boolean; crop:()=>void; recognize:()=>void; copyLink?:()=>void; exportImage:(copy:boolean)=>void};

export function ImageActions({children,disabled,crop,recognize,copyLink,exportImage}:Props) {
  const popup=useRef<HTMLDivElement>(null);
  const trigger=useRef<HTMLButtonElement>(null);
  const actions=[
    {name:translate("切り抜く"),icon:Crop,run:crop},
    {name:translate("画像をコピー"),icon:Copy,run:()=>exportImage(true)},
    ...copyLink ? [{name:translate("要約用の Markdown をコピー"),icon:Link2,run:copyLink}] : [],
    {name:translate("画像を保存"),icon:Download,run:()=>exportImage(false)},
    {name:translate("文字を再認識"),icon:ScanText,run:recognize},
  ];
  function open(event:MouseEvent) {
    event.preventDefault();
    if (disabled) return;
    const menu=popup.current!;
    const anchor=trigger.current!.getBoundingClientRect();
    const pointer=event.type==="contextmenu" && (event.clientX || event.clientY);
    menu.showPopover();
    const left=pointer ? event.clientX : anchor.right-menu.offsetWidth;
    const top=pointer ? event.clientY : anchor.bottom+4;
    menu.style.left=`${Math.max(6,Math.min(left,innerWidth-menu.offsetWidth-6))}px`;
    menu.style.top=`${Math.max(6,Math.min(top,innerHeight-menu.offsetHeight-6))}px`;
    menu.querySelector("button")?.focus();
  }
  return <div className="shot-preview" onContextMenu={open}>
    {children}
    <div className="shot-tools">
      <button type="button" aria-label={actions[0].name} disabled={disabled} onClick={crop}><Crop/></button>
      <button type="button" ref={trigger} aria-label={translate("画像の操作")} aria-haspopup="menu" disabled={disabled} onClick={open}><Ellipsis/></button>
    </div>
    <div className="shot-menu" ref={popup} role="menu" popover="auto" aria-label={translate("画像の操作")} onKeyDown={event=>{
      if (event.key==="Escape") {popup.current?.hidePopover();trigger.current?.focus();return;}
      if (event.key!=="ArrowDown" && event.key!=="ArrowUp") return;
      event.preventDefault();
      const items=Array.from(event.currentTarget.querySelectorAll("button"));
      const index=items.indexOf(document.activeElement as HTMLButtonElement);
      items[(index+(event.key==="ArrowUp" ? -1 : 1)+items.length)%items.length].focus();
    }}>
      {actions.map(({name,icon:Icon,run})=><button key={name} type="button" role="menuitem" disabled={disabled} onClick={()=>{
        popup.current?.hidePopover(); trigger.current?.focus({preventScroll:true}); run();
      }}><Icon/>{name}</button>)}
    </div>
  </div>;
}
