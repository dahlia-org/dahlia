import { createMemo, createSignal, Show } from "solid-js";
import type { AgentIdentity } from "../../contract/assistant";
import { avatarFor } from "../../contract/agent-avatar";
import "./avatar.css";

export function AgentAvatar(props:{agent:AgentIdentity}) {
  const profile=createMemo(()=>avatarFor(props.agent));
  const mascot=()=>profile().avatar.slice("mascot:".length);
  const [failed,fail]=createSignal<string>();
  return <span aria-hidden="true" class="agent-avatar" data-mascot={mascot()} style={{"background-color":profile().color}}>
    <Show when={failed()!==mascot() && mascot()} keyed fallback={Array.from(props.agent.name)[0] || mascot()}>
      {name=><img src={"./mascots/AgentMascot"+name+".webp"} alt="" draggable="false" onError={()=>queueMicrotask(()=>fail(name))}/>}
    </Show>
  </span>;
}
