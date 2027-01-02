import { For, Show } from "solid-js";
import type { JSX } from "@solidjs/web";
import { tabStyles } from "./tab-styles";

type Tab<T> = {value:T;label:JSX.Element;disabled?:boolean;keepMounted?:boolean;shortcut?:string;content:()=>JSX.Element};

export function Tabs<T extends string>(props:{label:string;items:readonly Tab<T>[];value:T;select:(value:T)=>void}) {
  const id = crypto.randomUUID();
  function move(event:KeyboardEvent & {currentTarget:HTMLButtonElement}) {
    if (event.isComposing || event.defaultPrevented) return;
    const button = event.currentTarget;
    const buttons = Array.from(button.parentElement!.querySelectorAll<HTMLButtonElement>("button:not(:disabled)"));
    const index = buttons.indexOf(button);
    const next = event.key==="Home" ? 0 : event.key==="End" ? buttons.length-1 :
      event.key==="ArrowLeft" ? index-1 : event.key==="ArrowRight" ? index+1 : undefined;
    if (next===undefined) return;
    event.preventDefault();
    const target = buttons[(next+buttons.length)%buttons.length];
    target?.focus();
    target?.click();
  }
  return <>
    <div data-slot="tabs-list" role="tablist" aria-label={props.label} class={tabStyles.list}>
      <For each={props.items}>{tab=>
        <button type="button" data-slot="tabs-trigger" role="tab" id={id+"-tab-"+tab.value} class={tabStyles.trigger}
          aria-keyshortcuts={tab.shortcut} aria-controls={id+"-panel-"+tab.value} aria-selected={tab.value===props.value ? "true" : "false"}
          data-state={tab.value===props.value ? "active" : "inactive"} disabled={tab.disabled}
          tabindex={tab.value===props.value ? 0 : -1} onKeyDown={move} onClick={()=>props.select(tab.value)}>{tab.label}</button>
      }</For>
    </div>
    <For each={props.items}>{tab=>
      <div data-slot="tabs-content" role="tabpanel" id={id+"-panel-"+tab.value} class={tabStyles.content}
        aria-labelledby={id+"-tab-"+tab.value} tabindex={0} hidden={tab.value!==props.value}>
        <Show when={tab.keepMounted || tab.value===props.value}>{tab.content()}</Show>
      </div>
    }</For>
  </>;
}
