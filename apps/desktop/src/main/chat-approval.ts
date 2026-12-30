import type { AssistantRequests, ChatTarget } from "../contract/assistant";
import { isDraftAddress, storedAddress } from "../contract/chat-draft";
import { chatKey } from "../contract/chat-queue";
import { approvalModes, limitedApproval, type ApprovalMode, type ToolProposal } from "../contract/tool-review";
import type { ReviewSettings, ReviewAction } from "../contract/provider";
import { runsInHome } from "../contract/tasks";
import type { Store } from "../storage/store";

export type ApprovalPolicy = {
  workerLimit?:ApprovalMode;
  mode:()=>ApprovalMode;
  settings:()=>ReviewSettings|undefined;
  validate:()=>void;
};

export function reviewAction(details:ToolProposal):Omit<ReviewAction,keyof ReviewSettings>|undefined {
  switch (details.kind) {
    case "external": return {tool:details.name,input:{
      owner:details.owner,...(details.owner==="Dahlia" && {serverId:details.serverId}),
      host:details.host,service:details.service,arguments:JSON.parse(details.arguments),
    }};
    case "schedule": {
      if (runsInHome(details.draft.trigger) && (!details.previous || !runsInHome(details.previous.trigger))) return;
      const input=structuredClone(details);
      if (input.previous?.calendar) delete input.previous.calendar.conditions;
      if (input.draft.calendar) delete input.draft.calendar.conditions;
      return {tool:"schedule",input};
    }
    case "soul": return {tool:"soul_write",input:structuredClone(details)};
    case "settings": return {tool:"settings_set",input:structuredClone(details)};
  }
}

type ApprovalStore = Pick<Store,"assistant"|"preferences">;

export class ChatApprovals {
  private choices=new Map<string,ApprovalMode>();

  private mode(target:ChatTarget,thread:string):ApprovalMode {
    return this.choices.get(chatKey({...target,thread})) ?? "autoReview";
  }

  state(store: ApprovalStore,target:ChatTarget,thread="",initial?:ApprovalMode) {
    const current=target.scope==="agent" && !isDraftAddress(thread) && store.assistant.isWorker(target.id,thread)
      ? this.mode(target,store.assistant.turns.currentThread(target.id)) : undefined;
    const workerLimit=initial ? limitedApproval(initial,current ?? "ask") : current;
    return {approval:workerLimit ?? this.mode(target,thread),workerLimit};
  }

  checkDraft(target:ChatTarget,expected:ApprovalMode="autoReview",draft="") {
    if (!isDraftAddress(draft) || this.mode(target,draft)!==expected) throw new Error("会話と承認方法を確認してください。");
  }

  openHome(assistant:ApprovalStore["assistant"],agent:string) {
    const target={scope:"agent",id:agent} as const;
    const home=assistant.turns.open(agent);
    this.homeOpened(assistant,target,home.thread);
    return home;
  }

  homeOpened(assistant:ApprovalStore["assistant"],target:ChatTarget,thread?:string) {
    if (target.scope!=="agent" || this.mode(target,"")==="autoReview" || !assistant.turns.currentThread(target.id)) return;
    // Only a background creation inherits a restriction. Explicit drafts and restores keep their own choice.
    if (thread && this.mode(target,"")==="ask") this.choices.set(chatKey({...target,thread}),"ask");
    this.forget(target,"");
  }

  acceptDraft(target:ChatTarget,thread:string,draft="") {
    const mode=this.mode(target,draft);
    if (mode==="autoReview") return false;
    this.choices.set(chatKey({...target,thread}),mode);
    this.forget(target,draft);
    return true;
  }

  change(store: ApprovalStore,input:AssistantRequests["setChatApproval"]["params"]) {
    const {thread,mode,previous}=input;
    if (input.scope==="agent" && thread==="") store.assistant.turns.requireEmptyHome(input.id);
    const draft=isDraftAddress(thread);
    const selected=!draft && store.assistant.thread(input,thread);
    if (!draft && (!selected || selected.archived || selected.worker || selected.settled) ||
        !approvalModes.includes(mode) || this.mode(input,thread)!==previous) {
      throw new Error("会話と承認方法を確認してください。");
    }
    if (draft) store.assistant.requireChat(storedAddress(input));
    if (mode==="autoReview") this.forget(input,thread);
    else this.choices.set(chatKey(input),mode);
  }

  forget(target:ChatTarget,thread:string) { this.choices.delete(chatKey({...target,thread})); }

  automation(store:ApprovalStore,agent:string,validate:()=>void):ApprovalPolicy {
    const target={scope:"agent",id:agent} as const;
    const current=()=>this.mode(target,store.assistant.turns.currentThread(agent));
    const limit=current();
    return {validate,mode:()=>limitedApproval(current(),limit),settings:()=>reviewSettings(store)};
  }

  policy(store: ApprovalStore,target:ChatTarget,thread:string,validate:()=>void):ApprovalPolicy|undefined {
    const {workerLimit}=this.state(store,target,thread);
    if (target.scope==="agent" && !workerLimit && !store.assistant.directConversation(target.id,thread)) return;
    return {
      workerLimit,mode:()=>this.state(store,target,thread,workerLimit).approval,validate,
      settings:()=>reviewSettings(store),
    };
  }
}

function reviewSettings(store:ApprovalStore) {
  const {reviewProvider:provider,reviewModel:model,triageHost}=store.preferences.read();
  if (!!provider!==!!model) throw new Error("審査モデルを確認してください。");
  return model ? {model:{provider,model},triageHost} : undefined;
}
