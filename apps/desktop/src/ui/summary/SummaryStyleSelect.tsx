import { For, Show } from "solid-js";
import { summaryStyles, type SummaryStyle } from "../../contract/ai-preferences";
import { createTranslator } from "../language";
import { summaryStyleDescriptions } from "./style-descriptions";

export function SummaryStyleSelect(props:{value:SummaryStyle|"";defaultStyle?:SummaryStyle;setting?:boolean;disabled:boolean;choose:(style:SummaryStyle|"")=>void}) {
  const t=createTranslator();
  const style=()=>props.value || props.defaultStyle;
  return <select aria-description={style() && t(summaryStyleDescriptions[style()!])} aria-label={t("要約スタイル")} value={props.value} disabled={props.disabled} onChange={event=>props.choose(event.currentTarget.value as SummaryStyle|"")}>
    <Show when={!props.setting}><option value="">{t(summaryStyles[props.defaultStyle ?? "standard"])}{t("（既定）")}</option></Show>
    <For each={Object.entries(summaryStyles)}>{([key,label])=><option value={key}>{t(label)}</option>}</For>
  </select>;
}
