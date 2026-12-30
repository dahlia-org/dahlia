import { sameChoice, unattendedModelMissing } from "../contract/agent-model";
import type { Preferences } from "../contract/preferences";
import type { ChatDestination, ChatTarget } from "../contract/assistant";
import { defaultChatModel } from "../contract/generation-models";
import { chatModel } from "./chat-model";
import type { AssistantProvider, ModelChoice, ProviderRuntime } from "../contract/provider";
import type { Store } from "../storage/store";

export type ChatConnection = Pick<AssistantProvider,"accountRevision"|"serviceSignal">;

export function canvasModel(store:Pick<Store,"preferences">,settings=store.preferences.read()) {
  const choice=store.preferences.recentChatModel() ?? defaultChatModel(settings);
  return settings.modelVisibility[`${choice.provider}/${choice.model}`]===false ? {provider:"",model:""} : choice;
}

export async function prepareCanvas(store:Pick<Store,"assistant"|"preferences"|"library">,runtime:ChatConnection & Pick<ProviderRuntime,"models">,id:string,expected?:ChatDestination) {
  const choice=canvasModel(store);
  const beforeSend=pinChatDestination(store,runtime,{id},undefined,expected,settings=>canvasModel(store,settings));
  await chatModel(runtime,choice);
  beforeSend();
  return {choice,beforeSend};
}

export function pinChatDestination(store: Pick<Store,"assistant"|"preferences"|"library">, runtime:ChatConnection, target:ChatTarget,
  choice?:ModelChoice|null, expected?:ChatDestination, defaults:(settings:Preferences)=>ModelChoice=defaultChatModel) {
  function current():ChatDestination {
    if (target.scope==="agent") {
      const selected=store.assistant.botModel(target.id);
      if (!selected) throw new Error(unattendedModelMissing);
      if (!sameChoice(selected,choice ?? null)) throw new Error("送信先が変わりました。モデルと会話を確認してください。");
    }
    const {provider,model,thinking}=choice ?? defaults(store.preferences.chatSettings());
    const agent=target.scope==="agent" ? store.assistant.agent(target.id) : undefined;
    return {provider,model,thinking,accountRevision:runtime.accountRevision,
      agentRevision:agent?.revision,memoryRevision:agent ? store.preferences.memoryRevision() : undefined};
  }
  const destination=expected ?? current();
  function validate() {
    const actual=current();
    if (destination.accountRevision!==actual.accountRevision) throw new Error("接続が変更されました。送信先を確認してください。");
    if (destination.provider!==actual.provider || destination.model!==actual.model ||
        destination.thinking!==actual.thinking || destination.agentRevision!==actual.agentRevision || destination.memoryRevision!==actual.memoryRevision) {
      throw new Error("送信先が変わりました。モデルと会話を確認してください。");
    }
    if (!target.scope && store.library.metadata(target.id).trashed) throw new Error("会議はゴミ箱にあります。会議を復元してください。");
  }
  validate();
  return validate;
}
