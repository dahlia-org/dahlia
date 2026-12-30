import { sameChoice, type AgentModelEdits } from "../contract/agent-model";
import type { AssistantRequests } from "../contract/assistant";
import { defaultModel } from "../contract/generation-models";
import { type ProviderRuntime } from "../contract/provider";
import type { Handlers } from "../contract/request";
import type { Store } from "../storage/store";
import type { AgentTurns } from "./agent-turns";
import { pinChatDestination, type ChatConnection } from "./chat-destination";
import { requireModel } from "./chat-model";

type Requests = Pick<AssistantRequests,"agentModels"|"saveAgentModels"|"saveAgentIdentity"|"saveAgent">;

export function agentSettings(store:Pick<Store,"assistant"|"preferences"|"library">,runtime:Pick<ProviderRuntime,"models"> & ChatConnection,changed:(id:string)=>void,
  turns:Pick<AgentTurns,"greet"|"greetingConnection">):Handlers<Requests> {
  const {assistant,preferences}=store;
  async function validate(edits:AgentModelEdits) {
    const edit=edits.unattended;
    if (!edit || edit.choice===null) return {unattended:edit};
    const catalog=await runtime.models(false,edit.choice.provider);
    return {unattended:{expected:edit.expected,choice:requireModel(catalog,edit.choice)}};
  }
  function saved(id:string) {
    changed(id);
    return id;
  }
  return {
    agentModels:({id})=>{
      const state=preferences.agentModels(id);
      const {accountRevision}=runtime;
      return accountRevision===undefined ? state : {...state,accountRevision};
    },
    saveAgentModels:async input=>saved(assistant.saveModels(input.id,await validate(input))),
    saveAgentIdentity:input=>saved(assistant.saveIdentity(input)),
    saveAgent:({greeting,...input})=>{
      if (greeting!==undefined && (input.id!=="" || !greeting?.provider || !greeting.model || !sameChoice(greeting,input.unattended?.choice ?? null))) {
        throw new Error("最初のメッセージの送信先を確認してください。");
      }
      const check=greeting && pinChatDestination(store,runtime,{scope:"personal",id:""},input.unattended?.choice,greeting);
      function save(edits:AgentModelEdits) {
        check?.();
        const destination=greeting && {...defaultModel(greeting),connection:turns.greetingConnection(greeting)};
        const id=assistant.saveAgent({...input,...edits},destination);
        if (destination) turns.greet(id);
        return saved(id);
      }
      return input.unattended ? validate(input).then(save) : save({});
    },
  };
}
