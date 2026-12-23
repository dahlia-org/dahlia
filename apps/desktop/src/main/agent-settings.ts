import { agentModelKinds, type AgentModelEdits } from "../contract/agent-model";
import type { AssistantRequests } from "../contract/assistant";
import { defaultModel } from "../contract/generation-models";
import { harnessName, type ProviderRuntime } from "../contract/provider";
import type { Handlers } from "../contract/request";
import type { Store } from "../storage/store";
import type { AgentTurns } from "./agent-turns";
import { pinChatDestination, type ChatConnection } from "./chat-destination";
import { requireModel } from "./chat-model";

type Requests = Pick<AssistantRequests,"agentModels"|"saveAgentModels"|"saveAgentIdentity"|"saveWorkerApproval"|"saveAgent"|"memoryStatus">;

export function agentSettings(store:Pick<Store,"assistant"|"preferences"|"library">,runtime:Pick<ProviderRuntime,"models"> & ChatConnection,changed:(id:string)=>void,
  turns:Pick<AgentTurns,"greet"|"greetingConnection">):Handlers<Requests> {
  const {assistant,preferences}=store;
  async function validate(edits:AgentModelEdits) {
    const providers=new Set(agentModelKinds.map(kind=>edits[kind]?.choice?.provider).filter(Boolean));
    const catalog=providers.size ? await runtime.models(false,providers.size===1 ? [...providers][0] : undefined) : [];
    const result:AgentModelEdits={};
    for (const kind of agentModelKinds) {
      const edit=edits[kind];
      if (kind==="intake" && edit?.choice && harnessName(edit.choice)!=="Pi") throw new Error("取り込みには Pi を選択してください。");
      if (edit) result[kind]={expected:edit.expected,choice:edit.choice===null ? null : requireModel(catalog,edit.choice)};
    }
    return result;
  }
  function saved(id:string) {
    changed(id);
    return id;
  }
  return {
    memoryStatus:()=>preferences.memoryStatus(),
    agentModels:({id})=>{
      const state=preferences.agentModels(id);
      const {accountRevision}=runtime;
      return accountRevision===undefined ? state : {...state,accountRevision};
    },
    saveAgentModels:async input=>saved(assistant.saveModels(input.id,await validate(input))),
    saveAgentIdentity:input=>saved(assistant.saveIdentity(input)),
    saveWorkerApproval:input=>saved(assistant.saveWorkerApproval(input)),
    saveAgent:({greeting,...input})=>{
      if (greeting!==undefined && (input.id!=="" || !greeting?.provider || !greeting.model)) {
        throw new Error("最初のメッセージの送信先を確認してください。");
      }
      const check=greeting && pinChatDestination(store,runtime,{scope:"personal",id:""},undefined,greeting,defaultModel);
      function save(edits:AgentModelEdits) {
        check?.();
        const destination=greeting && {...defaultModel(greeting),connection:turns.greetingConnection(greeting)};
        const id=assistant.saveAgent({...input,...edits},destination);
        if (destination) turns.greet(id);
        return saved(id);
      }
      return input.unattended || input.intake ? validate(input).then(save) : save({});
    },
  };
}
