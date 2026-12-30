import type { ChatDestination, ChatRequest, ChatTarget } from "../contract/assistant";
import type { DisplayLanguage } from "../contract/appearance";
import { defaultChatModel } from "../contract/generation-models";
import type { AssistantProvider, Completion, ModelChoice, ProviderRuntime } from "../contract/provider";
import type { WorkspaceChange } from "../contract/workspace";
import { storedBinding, type RestartBinding, type RestartCandidate } from "../storage/chat-restarts";
import type { Store } from "../storage/store";
import type { AssistantRuns } from "./assistant-runs";
import { chatModel } from "./chat-model";
import { chatDelta } from "./chat-operations";
import { generationContext } from "./generation-context";
import { generationLimit } from "./generation-slots";

type ChatRecoveryStore = Pick<Store,"assistant"|"preferences"|"library"|"details"|"documents"|"requireMeeting">;

export const restartInstruction="Dahlia restarted during the response. Continue the original request, including any confirmed follow-ups. Check whether an action already took effect before repeating it. You have no tools in this continuation. Do not claim to have performed actions.";

function fingerprint({system,prompt}:Completion) {
  return new Bun.CryptoHasher("sha256").update(JSON.stringify([system,prompt])).digest("hex");
}

export function recoveryBinding(input:ChatRequest,connection:string|undefined,request:Completion,
  {agentRevision,memoryRevision}:Pick<ChatDestination,"agentRevision"|"memoryRevision">={}):RestartBinding|undefined {
  if (!connection || input.references?.length || input.external || input.searchMeetings || input.followTranscript) return;
  const {id,scope}=input;
  const {provider,model,thinking}=request;
  return {target:{id,scope},connection,model:{provider,model,thinking},
    source:{kind:"manual",first:!input.thread,fingerprint:fingerprint(request),agentRevision,memoryRevision}};
}

type Hooks={
  changed:(change:WorkspaceChange)=>void;
  language?:()=>DisplayLanguage;
  pending?:(target:ChatTarget)=>ReadonlySet<string>;
  available:()=>boolean;
};

export class ChatRecovery {
  private waiting:RestartCandidate[]=[];
  private active=0;
  private closing=false;

  constructor(private store:ChatRecoveryStore,private provider:AssistantProvider & Pick<ProviderRuntime,"models">,
    private runs:AssistantRuns,private hooks:Hooks) {}

  start() {
    this.waiting=this.store.assistant.restarts.pending();
    this.refresh();
  }

  get queued() { return this.waiting.map(item=>item.thread); }

  shutdown() {
    this.closing=true;
    this.waiting=[];
  }

  refresh() {
    if (!this.waiting.length || this.closing || !this.hooks.available()) return;
    const {assistant}=this.store;
    for (let remaining=this.waiting.length;remaining>0 && this.waiting.length && this.active<generationLimit;remaining--) {
      const candidate=this.waiting.shift()!;
      const {thread}=candidate;
      try {
        const binding=storedBinding(candidate.binding);
        const {target}=binding;
        if (this.hooks.pending?.(target).has(thread)) throw new Error("Manual input pending");
        if (this.runs.full(target)) {
          this.waiting.push(candidate);
          continue;
        }
        const request=this.restore(candidate,binding);
        const run=this.runs.begin({...target,thread,operation:"chat"},{accept:()=>assistant.restarts.resume(candidate)});
        this.active++;
        void this.execute(run,request).catch(()=>console.warn("Chat continuation unavailable"));
      } catch { assistant.restarts.disarm(candidate); }
    }
  }

  private restore(candidate:RestartCandidate,{target,model,connection,source}:RestartBinding):Completion {
    const {thread,position,through}=candidate;
    const {assistant}=this.store;
    if (source.kind!=="manual") throw new Error("Invalid chat origin");
    const {prompt,freshSession,images,followUps}=assistant.restarts.inputs(candidate);
    const rebuild=()=>{
      const settings=this.store.preferences.read();
      const selected=assistant.threadModel(target,thread);
      const current:ModelChoice=selected ?? defaultChatModel(settings);
      if (target.scope==="agent" && !selected || !settings.continueAfterRestart || !connection || this.provider.connectionId!==connection || settings.profilePath ||
          model.provider!==current.provider || model.model!==current.model || model.thinking!==current.thinking ||
          assistant.chatPosition(target,thread)!==through || assistant.thread(target,thread)?.settled ||
          target.scope==="agent" && (!assistant.directConversation(target.id,thread) || assistant.agent(target.id).revision!==source.agentRevision)) {
        throw new Error("Chat destination changed");
      }
      const context=generationContext(this.store,{...target,operation:"chat",thread:source.first ? undefined : thread,prompt,freshSession},
        {...settings,provider:model.provider,model:model.model},{retry:position,display:this.hooks.language?.()});
      const request=context.completion(settings.profile);
      if (context.memoryRevision!==source.memoryRevision || fingerprint(request)!==source.fingerprint) throw new Error("Chat context changed");
      return target.scope==="agent" ? {...context.completion(settings.profile,undefined,thread),cwd:assistant.home(target.id).path} : request;
    };
    const request=rebuild();
    return {...request,thinking:model.thinking,images,background:true,beforeSend:()=>{ rebuild(); },
      system:`${request.system}\n${restartInstruction}`,prompt:JSON.stringify({...JSON.parse(request.prompt),followUps})};
  }

  private async execute(run:ReturnType<AssistantRuns["begin"]>,request:Completion) {
    const {question,controller:{signal},id,scope,thread}=run;
    const target={id,scope};
    const notify=()=>this.hooks.changed({kind:"conversation",target,thread});
    const partial=run.partial={attempt:question!.attempt,text:""};
    const {assistant}=this.store;
    try {
      notify();
      await chatModel(this.provider,request,!!request.images,signal);
      signal.throwIfAborted();
      request.beforeSend?.();
      const body=await this.provider.complete({...request,onWaiting:this.runs.waitingStatus(run,notify)},signal,
        chatDelta(assistant.work,thread,partial,signal));
      signal.throwIfAborted();
      if (!body.trim()) throw new Error("Empty response");
      assistant.finishQuestion(target,question!,body);
    } catch {
      if (!this.closing) assistant.failQuestion(question!,signal.aborted,false);
    } finally {
      this.runs.finish(run);
      this.active--;
      if (!this.closing) { notify(); this.refresh(); }
    }
  }
}
