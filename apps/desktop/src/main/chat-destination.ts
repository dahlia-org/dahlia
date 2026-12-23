import type { ChatDestination, ChatTarget } from "../contract/assistant";
import { defaultChatModel } from "../contract/generation-models";
import type { AssistantProvider, ModelChoice } from "../contract/provider";
import type { Store } from "../storage/store";

export type ChatConnection = Pick<AssistantProvider,"accountRevision">;

export function pinChatDestination(store: Pick<Store,"assistant"|"preferences"|"library">, runtime:ChatConnection, target:ChatTarget,
  choice?:ModelChoice|null, expected?:ChatDestination, defaults=defaultChatModel) {
  function current():ChatDestination {
    const {provider,model,thinking}=choice ?? defaults(store.preferences.read());
    const agent=target.scope==="agent" ? store.assistant.agent(target.id) : undefined;
    return {provider,model,thinking,accountRevision:runtime.accountRevision,
      agentRevision:agent?.revision,memoryRevision:agent?.remember ? store.preferences.memoryRevision() : undefined};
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
