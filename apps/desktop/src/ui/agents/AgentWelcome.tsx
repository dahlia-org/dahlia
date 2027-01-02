import { For, Show } from "solid-js";
import { ArrowUpLeft, CalendarClock, ListChecks, Sparkles, Workflow } from "@lucide/solid";
import type { Agent } from "../../contract/assistant";
import { AgentAvatar } from "./AgentAvatar";
import { createTranslator } from "../language";
import { agentRole, starters } from "./agent-starters";

const icons={Sparkles,ListChecks,Workflow,CalendarClock};

export function AgentWelcome(props:{agent:Agent;suggest?:(value:string)=>void}) {
  const t=createTranslator();
  return <div class="empty agent-welcome">
    <AgentAvatar agent={props.agent}/>
    <b>{t("こんにちは、{0} です。",props.agent.name)}</b>
    <p>{agentRole(props.agent) || t("まず、どんな仕事を手伝いましょうか？")}</p>
    <Show when={props.suggest}><div class="starter-list">
      <For each={starters(props.agent,t)}>{item=>{
        const Icon=icons[item.icon];
        return <button onClick={()=>props.suggest?.(item.text)}><Icon/><span>{item.text}</span><ArrowUpLeft/></button>;
      }}</For>
    </div></Show>
  </div>;
}
