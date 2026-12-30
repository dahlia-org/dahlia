import { useId, useRef } from "react";
import { ChevronDown, type LucideIcon } from "lucide-react";
import { positionSummaryPopover } from "./popover";

export type SummaryAction = {label:string; icon:LucideIcon; detail?:string; separate?:boolean; disabled?:boolean; run:()=>void};
type Props = {label:string; icon:LucideIcon; disabled:boolean; hint?:string; actions:SummaryAction[]};

export function SummaryMenu({label,icon:Icon,disabled,hint,actions}:Props) {
  const id=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  const menu=useRef<HTMLDivElement>(null);
  function close() {
    menu.current?.hidePopover();
    trigger.current?.focus({preventScroll:true});
  }
  return <>
    <button type="button" ref={trigger} aria-haspopup="menu" popoverTarget={id} disabled={disabled} aria-description={hint}>
      <Icon aria-hidden/>{label}<ChevronDown aria-hidden/>
    </button>
    <div id={id} ref={menu} role="menu" popover="auto" className="summary-menu" aria-label={label}
      onToggle={event=>{
        if (event.newState!=="open" || !trigger.current) return;
        positionSummaryPopover(event.currentTarget,trigger.current);
        event.currentTarget.querySelector("button:enabled")?.scrollIntoView({block:"nearest"});
        event.currentTarget.querySelector<HTMLButtonElement>("button:enabled")?.focus({preventScroll:true});
      }} onKeyDown={event=>{
        if (event.key==="Escape" || event.key==="Tab") { close(); return; }
        if (!["ArrowUp","ArrowDown","Home","End"].includes(event.key)) return;
        event.preventDefault();
        const buttons=Array.from(event.currentTarget.querySelectorAll<HTMLButtonElement>("button:enabled"));
        const current=buttons.indexOf(document.activeElement as HTMLButtonElement);
        const next=event.key==="Home" ? 0 : event.key==="End" ? buttons.length-1 : current+(event.key==="ArrowUp" ? -1 : 1);
        buttons[(next+buttons.length)%buttons.length]?.focus();
      }}>
      {actions.map(({label,icon:ItemIcon,detail,separate,disabled:unavailable,run})=><button key={label} type="button" role="menuitem" tabIndex={-1}
        disabled={disabled || unavailable} data-separate={separate || undefined} onClick={()=>{close();run();}}>
        <ItemIcon aria-hidden/><span>{label}{detail && <small>{detail}</small>}</span>
      </button>)}
    </div>
  </>;
}
