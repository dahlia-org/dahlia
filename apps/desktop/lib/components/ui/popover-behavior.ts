export const controls = "button:not(:disabled),select:not(:disabled),input[type=checkbox]:not(:disabled),input[type=range]:not(:disabled)";

export function positionPopover(button:HTMLElement,popup:HTMLElement,initial:string,align:"start"|"end",side:"above"|"auto") {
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
  const cleanup=()=>{
    observer.disconnect();
    window.removeEventListener("resize",position);
    window.removeEventListener("scroll",position,true);
  };
  position();
  popup.querySelector<HTMLElement>(initial)?.focus({preventScroll:true});
  return cleanup;
}

type KeyEvent=Pick<KeyboardEvent,"key"|"target"|"preventDefault"|"stopPropagation"|"defaultPrevented"> & {isComposing?:boolean};

export function popoverKeys(event:KeyEvent,panel:HTMLElement,close:()=>void) {
  if (event.defaultPrevented || event.isComposing) return;
  if (event.key==="Escape") {
    event.preventDefault();
    event.stopPropagation();
    close();
    return;
  }
  if (event.target instanceof Element && event.target.matches('select,input:not([type=checkbox]),textarea,[contenteditable=true]')) return;
  const items=Array.from(panel.querySelectorAll<HTMLElement>(controls));
  const index=items.indexOf(document.activeElement as HTMLElement);
  const next=event.key==="ArrowDown" ? index+1 : event.key==="ArrowUp" ? index-1 :
    event.key==="Home" ? 0 : event.key==="End" ? items.length-1 : undefined;
  if (next===undefined) return;
  event.preventDefault();
  items[(next+items.length)%items.length]?.focus();
}
