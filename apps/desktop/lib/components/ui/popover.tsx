import { For, onCleanup } from "solid-js";
import type { JSX } from "@solidjs/web";
import { controls, popoverKeys, positionPopover } from "./popover-behavior";

type Trigger = {label:string;triggerClass?:string;disabled?:boolean;trigger:JSX.Element;class?:string;align?:"start"|"end"};

export function Popover(props:Trigger & {menu?:boolean;onOpenChange?:(open:boolean)=>void;initial?:string;description?:string;children:(close:()=>void)=>JSX.Element}) {
  const id = crypto.randomUUID();
  let button!:HTMLButtonElement, panel!:HTMLDivElement;
  let cleanup:(()=>void)|undefined;
  onCleanup(()=>cleanup?.());
  function close() {
    panel.hidePopover();
    button.focus({preventScroll:true});
  }
  function toggle(event:ToggleEvent) {
    cleanup?.();
    cleanup = undefined;
    props.onOpenChange?.(event.newState==="open");
    if (event.newState==="open") cleanup=positionPopover(button,panel,props.initial ?? controls,props.align ?? "start","auto");
  }
  return <>
    <button ref={button} class={props.triggerClass} type="button" disabled={props.disabled} popovertarget={id} aria-label={props.label} aria-description={props.description}
      aria-haspopup={props.menu ? "menu" : undefined}>{props.trigger}</button>
    <div ref={panel} id={id} popover="auto" class={props.class} role={props.menu ? "menu" : "group"}
      aria-label={props.label} onToggle={toggle} onKeyDown={event=>popoverKeys(event,panel,close)}>
      {props.children(close)}
    </div>
  </>;
}

export function DropdownMenu<T extends string>(props:Trigger & {
  items:readonly {value:T;label:JSX.Element;disabled?:boolean}[];value:T;select:(value:T)=>void;
}) {
  return <Popover disabled={props.disabled} label={props.label} trigger={props.trigger} triggerClass={props.triggerClass} class={props.class} align={props.align} menu>
    {close=><For each={props.items}>{item=>
      <button type="button" role="menuitemradio" tabindex={-1} disabled={props.disabled || item.disabled}
        aria-checked={item.value===props.value ? "true" : "false"}
        onClick={()=>{close();props.select(item.value);}}>{item.label}</button>
    }</For>}
  </Popover>;
}
