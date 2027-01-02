import { Show } from "solid-js";
import type { JSX } from "@solidjs/web";

type Props={title?:JSX.Element;description?:JSX.Element;setting?:string;children:JSX.Element};

export function SettingsSection(props:Props) {
  const heading=crypto.randomUUID();
  return <div class="settings-section" role={props.title ? "group" : undefined} aria-labelledby={props.title ? heading : undefined} data-setting={props.setting}>
    <Show when={props.title}><h3 id={heading}>{props.title}</h3></Show>
    <Show when={props.description}><p>{props.description}</p></Show>
    <div class="settings-card">{props.children}</div>
  </div>;
}

export function SettingRow(props:Props & {stacked?:boolean}) {
  return <div class="setting-row" data-setting={props.setting} data-stacked={props.stacked || undefined}>
    <label><span class="setting-title">{props.title}</span>{props.children}</label>
    <Show when={props.description}><small id={props.setting}>{props.description}</small></Show>
  </div>;
}
