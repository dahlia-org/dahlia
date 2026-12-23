import type { AssistantRequests, ChatTarget } from "../contract/assistant";
import { isDraftAddress, storedAddress } from "../contract/chat-draft";
import { chatKey } from "../contract/chat-queue";
import { workerActive } from "../contract/tasks";
import { approvalModes, limitedApproval, type ApprovalMode, type ToolProposal } from "../contract/tool-review";
import type { ReviewSettings, ReviewAction } from "../contract/provider";
import type { Store } from "../storage/store";

export type ApprovalPolicy = {
  workerLimit?:ApprovalMode;
  mode:()=>ApprovalMode;
  settings:()=>ReviewSettings;
  validate:()=>void;
};

export function reviewAction(details:ToolProposal):ReviewAction|undefined {
  switch (details.kind) {
    case "external": return {tool:details.name,input:{host:details.host,service:details.service,arguments:JSON.parse(details.arguments)}};
    case "schedule": return {tool:"schedule",input:structuredClone(details)};
    case "soul": return {tool:"soul_write",input:structuredClone(details)};
    case "settings": return {tool:"settings_set",input:structuredClone(details)};
  }
}

type ApprovalStore = Pick<Store,"assistant"|"preferences">;

export class ChatApprovals {
  private choices=new Map<string,ApprovalMode>();

  private mode(target:ChatTarget,thread:string,limit?:ApprovalMode):ApprovalMode {
    const chosen=this.choices.get(chatKey({...target,thread}));
    return limit ? limitedApproval(chosen ?? limit,limit) : chosen ?? "autoReview";
  }

  state(store: ApprovalStore,target:ChatTarget,thread="",initial?:ApprovalMode) {
    const current=target.scope==="agent" && !isDraftAddress(thread) ? store.assistant.workerLimit(target.id,thread) : undefined;
    const workerLimit=initial ? limitedApproval(initial,current ?? "ask") : current;
    return {approval:this.mode(target,thread,workerLimit),workerLimit};
  }

  checkDraft(target:ChatTarget,expected:ApprovalMode="autoReview",draft="") {
    if (!isDraftAddress(draft) || this.mode(target,draft)!==expected) throw new Error("会話と承認方法を確認してください。");
  }

  acceptDraft(target:ChatTarget,thread:string,draft="") {
    const mode=this.mode(target,draft);
    if (mode==="autoReview") return false;
    this.choices.set(chatKey({...target,thread}),mode);
    this.forget(target,draft);
    return true;
  }

  change(store: ApprovalStore,input:AssistantRequests["setChatApproval"]["params"],initial?:ApprovalMode) {
    const {thread,mode,previous}=input;
    const draft=isDraftAddress(thread);
    const selected=!draft && store.assistant.thread(input,thread);
    const {approval,workerLimit}=this.state(store,input,thread,initial);
    if (!draft && (!selected || selected.archived || (selected.worker ? !workerLimit || workerActive(selected.worker) : selected.settled)) ||
        !approvalModes.includes(mode) || approval!==previous || workerLimit && limitedApproval(mode,workerLimit)!==mode) {
      throw new Error("会話と承認方法を確認してください。");
    }
    if (draft) store.assistant.requireChat(storedAddress(input));
    if (!workerLimit && mode==="autoReview") this.forget(input,thread);
    else this.choices.set(chatKey(input),mode);
  }

  forget(target:ChatTarget,thread:string) { this.choices.delete(chatKey({...target,thread})); }

  policy(store: ApprovalStore,target:ChatTarget,thread:string,validate:()=>void):ApprovalPolicy|undefined {
    const {workerLimit}=this.state(store,target,thread);
    if (target.scope==="agent" && !workerLimit && !store.assistant.directConversation(target.id,thread)) return;
    return {
      workerLimit,mode:()=>this.state(store,target,thread,workerLimit).approval,validate,
      settings:()=>{
        const {reviewProvider:provider,reviewModel:model,triageHost}=store.preferences.read();
        if (!!provider!==!!model) throw new Error("審査モデルを確認してください。");
        return {model:model ? {provider,model} : undefined,triageHost};
      },
    };
  }
}
