import { For, Show } from "solid-js";
import type { Microphone } from "../../contract/media";
import { translate as t } from "../language-core";

export function MicrophoneOptions(props:{devices?:Microphone[];selected:string}) {
  return <>
    <option value="" selected={!props.selected}>{t("システムのデフォルト")}</option>
    <Show when={props.selected && !props.devices?.some(device=>device.id===props.selected)}>
      <option disabled selected value={props.selected}>{t(props.devices ? "指定した機器（未接続）" : "選択中のマイク")}</option>
    </Show>
    <For each={props.devices}>{item=><option value={item.id} selected={props.selected===item.id}>{item.name}</option>}</For>
  </>;
}
