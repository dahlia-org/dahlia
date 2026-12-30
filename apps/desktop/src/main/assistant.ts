import { assistantGeneration, type GenerationServices, type GenerationStore } from "./assistant-generation";
import type { Handlers } from "../contract/request";
import { progressPage } from "../contract/chat-progress";
import { isDraftAddress } from "../contract/chat-draft";
import type { WorkspaceChange } from "../contract/workspace";
import { chatUpdateLimit, type AssistantRequests, type ChatTarget, type Thread } from "../contract/assistant";
import type { AIPreferences, SummaryAutomation } from "../contract/ai-preferences";
import { SummaryCanceled, SummaryTasks } from "./summary-tasks";
import type { AssistantProvider, ProviderRuntime } from "../contract/provider";
import { chatDelivery, prepareChat } from "./chat-delivery";
import { AssistantRuns } from "./assistant-runs";
import type { ChatAddress } from "../contract/chat-queue";
import { agentSettings } from "./agent-settings";
import { AgentTurns } from "./agent-turns";
import { compactChat } from "./chat-compaction";
import { ChatRecovery } from "./chat-recovery";
import { canvasModel, pinChatDestination, prepareCanvas } from "./chat-destination";
import { chatModel } from "./chat-model";
import { defaultChatModel, defaultModel, imagePlan, samePlan, summaryPlan } from "../contract/generation-models";
import { summaryImageRequests } from "./summary-image-review";
import { ChatApprovals } from "./chat-approval";
import { WorkerWaits, type WorkerBlocked } from "./worker-waits";
import { Delegations, type DelegationAvailability } from "./delegations";
import { ThreadDispatch } from "./thread-actions/dispatch";
import { proposeSkill } from "./skill-learning";
import type { Store } from "../storage/store";
import type { TrashHome } from "../storage/agent-removal";

type AssistantStore = Pick<Store,"assistant"|"preferences"|"tasks"|"threadRuns"|"delegations"|"library"|"documents"|
  "details"|"requireMeeting"|"imageBytes"|"shots">;

type AssistantServices = GenerationServices & {
  beforeRemoval?: (agent: string) => void;
  pendingThreads?: (target:ChatTarget) => ReadonlySet<string>;
  openRelated?:(address:ChatAddress)=>void|Promise<void>;
  agentTurnAvailable?:()=>boolean;
  agentReviewRequested?:()=>void;
  startWorker?: (origin:string,agent:string,runId:string)=>Promise<void>;
  workerBlocked?:WorkerBlocked;
  delegationAvailability?:DelegationAvailability;
  trashHome?: TrashHome;
};

export class Assistant {
  readonly workerWaits:WorkerWaits;
  readonly delegations:Delegations;
  readonly dispatch:ThreadDispatch;
  readonly recovery:ChatRecovery;
  readonly agentTurns:AgentTurns;
  private runs = new AssistantRuns();
  readonly approvals = new ChatApprovals();
  private readonly generation:ReturnType<typeof assistantGeneration>;
  private readonly store:AssistantStore;
  private summaries: SummaryTasks;

  constructor(
    store: GenerationStore,
    private provider: AssistantProvider & Pick<ProviderRuntime,"models">,
    private changed: (change: WorkspaceChange) => void,
    private services: AssistantServices,
  ) {
    this.store = store;
    this.summaries = new SummaryTasks(store, () => changed({kind:"summaries"}));
    this.workerWaits=new WorkerWaits(services.startWorker,services.workerBlocked);
    this.recovery=new ChatRecovery(store,provider,this.runs,{changed,language:services.settings?.language,
      pending:services.pendingThreads,available:()=>services.delegationAvailability?.()!=="busy"});
    this.dispatch=new ThreadDispatch(store,provider,this.runs,{available:services.delegationAvailability,changed,
      pending:services.pendingThreads,canvas:services.canvasState,wake:()=>this.workerWaits.refresh(),recovering:()=>this.recovery.queued});
    this.delegations=new Delegations(store,provider,{available:services.delegationAvailability,changed,
      occupied:()=>this.runs.occupiedThreads,wakeWaits:()=>this.workerWaits.refresh()});
    this.generation=assistantGeneration({store,provider,changed,services,runs:this.runs,approvals:this.approvals,
      summaries:this.summaries,workerWaits:this.workerWaits,delegations:this.delegations,dispatch:this.dispatch,
      updateThread:input=>this.updateThread(input)});
    this.agentTurns=new AgentTurns(store,provider,this.runs,this.workerWaits,{
      approvals:this.approvals,available:services.agentTurnAvailable ?? (()=>true),busy:()=>this.busy,language:services.settings?.language ?? (()=>"en"),
      pending:services.pendingThreads,changed,reviewRequested:services.agentReviewRequested,connections:services.connections,
    });
  }

  get busy() { return !!(this.runs.busy || this.recovery.queued.length || this.summaries.busy || this.delegations.busy); }

  get canvasDestination() {
    const choice=canvasModel(this.store);
    return choice.model ? {...choice,accountRevision:this.provider.accountRevision} : undefined;
  }

  summaryActivity() { return this.summaries.snapshot(); }

  state(id: string) {
    const document=this.runs.document(id);
    return {generating:document?.operation, generationRunId:document?.runId,
      creatingCanvasThread:this.runs.creatingCanvas(id)?.thread};
  }

  canvasBusy(id:string,thread:string) { return !!(this.runs.document(id) || this.runs.creatingCanvas(id) || this.runs.chat({id,thread})); }

  shutdown() {
    this.recovery.shutdown();
    this.dispatch.shutdown();
    this.delegations.shutdown();
    this.summaries.abort();
    this.runs.abortAll();
  }

  afterTranscript(id:string,settings:SummaryAutomation) {
    void this.summarize(id,settings).catch(error=>{
      if (error instanceof SummaryCanceled) return;
      this.services.errors.report(id, "summary", String(error));
      this.changed({kind:"status", id});
    });
  }

  private async summarize(id:string,initial:SummaryAutomation) {
    const settings=this.store.preferences.read();
    if (settings.summaryDriveEmail!==initial.summaryDriveEmail) settings.summaryDriveEmail="";
    settings.summaryImages &&= initial.summaryImages && samePlan(imagePlan(initial),imagePlan(settings));
    const base = this.store.documents.current({id,kind:"summary"});
    await this.generation.generate({id, operation: "summary", prompt: "", base}, {settings,driveRevision:initial.driveRevision});
  }

  private updateThread(input:AssistantRequests["updateThread"]["params"]) {
    if (this.runs.chat(input)) throw new Error("生成が進行中です。");
    if (input.archived && (this.services.pendingThreads?.(input).has(input.thread) || this.store.threadRuns.blocked(input).includes(input.thread) ||
      this.store.delegations.parentThreads(input).some(item=>item.parent===input.thread))) throw new Error("実行中・待機中の会話は移動できません。");
    const canvas = input.scope === undefined && this.services.canvasState?.(input.id);
    if (input.archived && canvas && canvas.canvasThread===input.thread && (canvas.canvasRecording || canvas.canvasRunning)) {
      throw new Error("ライブ Canvas の送信と生成を停止してください。");
    }
    this.store.assistant.update(input);
    if (input.archived) this.approvals.forget(input,input.thread);
    else if (input.archived===false) this.approvals.homeOpened(this.store.assistant,input);
    this.changed({kind:"conversation",target:{scope:input.scope,id:input.id},thread:input.thread});
  }

  private async compact(input:AssistantRequests["compactChat"]["params"]) {
    const {id,scope,thread}=input;
    const target={id,scope};
    if (this.activeThreads(target).has(thread)) throw new Error("生成が進行中です。");
    return this.runs.runCommand({...target,thread},"compact",thread=>this.changed({kind:"conversation",target,thread}),
      (signal,onWaiting)=>compactChat(this.store,this.provider,input,signal,onWaiting,this.services.settings?.language()));
  }

  private async learn({id,scope,thread,prompt,expected,choice}:AssistantRequests["learn"]["params"]) {
    const target={id,scope};
    const {assistant,library}=this.store;
    const settings=this.store.preferences.chatSettings();
    const {language}=settings;
    if (scope==="agent" && choice===undefined) choice=assistant.botModel(id);
    const beforeSend=pinChatDestination(this.store,this.provider,target,choice,expected,defaultModel);
    const {provider,model,thinking}=choice ? await chatModel(this.provider,choice,false) : defaultModel(settings);
    if (!provider || !model) throw new Error("チャット入力欄でモデルを選択してください。");
    if (!/^\/learn(?:\s|$)/.test(prompt)) throw new Error("/learn の後に学習内容を指定してください。");
    if (scope===undefined && library.metadata(id).trashed) throw new Error("会議を復元してください。");
    const messages=thread ? assistant.modelHistory(target,thread) : [];
    const request=prompt.slice(6).trim();
    if (!request && !messages.length) throw new Error("手順を入力するか会話を選択してください。");
    return this.runs.runCommand({...target,thread},"learn",thread=>this.changed({kind:"conversation",target,thread}),async (signal,onWaiting)=>{
      const draft=await proposeSkill(this.provider,assistant.skills,{provider,model,thinking,language,beforeSend,onWaiting},messages,signal,request);
      signal.throwIfAborted();
      if (scope===undefined && library.metadata(id).trashed) throw new Error("会議はゴミ箱にあります。");
      if (!draft) throw new Error("スキルの候補がありません。");
      return draft;
    });
  }

  preferencesChanged(previous: AIPreferences, settings: AIPreferences) {
    const changedModel = !samePlan(imagePlan(previous),imagePlan(settings));
    if (!samePlan(summaryPlan(previous),summaryPlan(settings)) || previous.summaryImages && (!settings.summaryImages || changedModel)) {
      this.summaries.abort();
      this.runs.abortAll("summary");
    }
  }

  private activeThreads(target:ChatTarget) {
    const blocked=new Set<string>();
    for (const run of this.runs.chats(target)) if (run.thread) blocked.add(run.thread);
    const canvas=target.scope===undefined && this.services.canvasState?.(target.id);
    if (canvas && canvas.canvasThread && (canvas.canvasRecording || canvas.canvasRunning)) blocked.add(canvas.canvasThread);
    return blocked;
  }

  outboxState(address:ChatAddress) {
    const run=this.runs.chat(address);
    return {...this.store.assistant.outboxState(address),accountRevision:this.provider.accountRevision,running:!!run,atCapacity:!run && this.runs.full(address),
      steerAttempt:run?.steering?.attempt,review:run?.reviews?.current};
  }

  private chatDirectory(target:ChatTarget,threads:Thread[]) {
    const active=this.activeThreads(target);
    const pending=this.services.pendingThreads?.(target);
    const parents=new Set(this.store.delegations.parentThreads(target).map(item=>item.parent));
    for (const thread of this.store.threadRuns.blocked(target)) parents.add(thread);
    for (const thread of threads) {
      if (active.has(thread.id)) thread.activity="running";
      else if (pending?.has(thread.id) || parents.has(thread.id)) thread.activity ??= "pending";
    }
    return target.scope==="agent" ? {threads,agentThread:this.store.assistant.turns.currentThread(target.id)} : {threads};
  }

  private conversationDetail(address:AssistantRequests["conversations"]["params"]) {
    const target=isDraftAddress(address.thread) ? {...address,thread:""} : address;
    const run = target.thread===undefined ? this.runs.chats(target).at(-1) : this.runs.chat(target);
    const {failure,held,...page} = this.store.assistant.conversationDetail(target,target.thread,target.before);
    const settings = this.store.preferences.read();
    const {model,followUp,calendar}=settings;
    const bot=target.scope==="agent";
    return {...page,recentModel:!bot && target.thread==="" ? this.store.preferences.recentChatModel() : undefined,
      accountRevision:this.provider.accountRevision,defaultModel:!bot && model ? defaultChatModel(settings) : undefined,running:!!run,activeThread:run?.thread,compacting:run?.compacting,
      runId:run?.runId,agentTurn:run?.agentTurn,agentTurnModel:run?.agentTurnModel,
      greetingStatus:!page.last && !run ? this.agentTurns.greetingStatus(target) : undefined,
      started:run?.started,waitingForModel:run?.waitingForModel,atCapacity:!run && this.runs.full(target),
      memoryRevision:target.scope==="agent" ? this.store.preferences.memoryRevision() : undefined,
      calendarEnabled:calendar && !!this.services.calendar,followUp,steerAttempt:target.thread===run?.thread ? run?.steering?.attempt : undefined,
      workers:target.scope === "agent" && target.thread && !target.before ? this.store.tasks.supervision.links(target.id,target.thread) : undefined,
      delegations:target.thread && !target.before ? this.store.delegations.list(target.thread) : undefined,
      incomingRuns:target.thread && !target.before && target.scope!=="agent" ? this.store.threadRuns.incoming(target.thread) : undefined,
      review:target.thread ? run?.reviews?.current ?? this.dispatch.reviewFor(target.thread)?.current : undefined,
      ...this.approvals.state(this.store,address,address.thread,run?.reviews?.policy?.workerLimit),reviewing:run?.reviews?.reviewing,
      failure:failure ? {...failure,detail:this.generation.failureDetail(failure.attempt)} : held};
  }

  conversation(target:AssistantRequests["conversations"]["params"]) {
    return {...this.chatDirectory(target,this.store.assistant.threads(target)),...this.conversationDetail(target)};
  }

  private refreshChat(target:AssistantRequests["refreshChat"]["params"]) {
    const {changed,includePage}=target;
    if (!Array.isArray(changed) || changed.length>chatUpdateLimit) throw new Error("会話を選択し直してください。");
    const threads=changed.map(id=>this.store.assistant.thread(target,id)).filter(row=>row!==undefined);
    return {...this.chatDirectory(target,threads),atCapacity:!this.runs.chat(target) && this.runs.full(target),
      page:includePage ? this.conversationDetail(target) : undefined};
  }

  runPersonalSchedule(prompt:string) {
    const target={scope:"personal",id:""} as const;
    const beforeSend=pinChatDestination(this.store,this.provider,target);
    return this.generation.generate({...target,operation:"chat",prompt},{beforeSend});
  }

  requests(materializeMeeting:(id:string)=>void): Handlers<AssistantRequests> {
    const {assistant} = this.store;
    const searches=new Map<string,AbortController>();
    return {
      searchChats:async input=>{
        const {surface}=input;
        if (!surface) return assistant.searchChats(input);
        if (!["sidebar","history","references"].includes(surface)) throw new Error("検索条件を確認してください。");
        searches.get(surface)?.abort();
        const controller=new AbortController();
        searches.set(surface,controller);
        try { return await assistant.searchChats(input,controller.signal); }
        finally { if (searches.get(surface)===controller) searches.delete(surface); }
      },
      ...chatDelivery(this.store,this.provider,this.services.media,materializeMeeting,(input,options)=>this.generation.generate({...input,operation:"chat"},options),this.services.settings?.language),
      compactChat:input=>{
        if (input.scope===undefined) materializeMeeting(input.id);
        return this.compact(input);
      },
      steerChat:input=>{
        if (input.scope===undefined) materializeMeeting(input.id);
        return this.runs.chat(input)?.steering?.submit(input) ?? false;
      },
      agents:()=>assistant.agents(),
      agentRoster:()=>assistant.agentRoster(),
      currentAgentThread:({id})=>assistant.turns.currentThread(id),
      agentProfile:({id})=>assistant.agent(id),
      mySkills:()=>assistant.skills.list(),
      setSkillPolicy:input=>{assistant.skills.setPolicy(input);this.changed({kind:"skills"});},
      skillVersion:({name,revision})=>assistant.skills.version(name,revision),
      saveSkill:input=>{assistant.skills.save(input);this.changed({kind:"skills"});},
      learn:input=>this.learn(input),
      ...agentSettings(this.store,this.provider,id=>this.changed({kind:"agents",id}),this.agentTurns),
      cancelGreeting:({id,thread})=>this.agentTurns.cancelGreeting(id,thread),
      removeAgent:input=>{
        if (this.runs.chats({scope:"agent",id:input.id}).length) throw new Error("生成中の会話を完了するか、中止してください。");
        this.services.beforeRemoval?.(input.id);
        assistant.removeAgent(input, this.services.trashHome);
        this.changed({kind:"agents",id:input.id});
        this.changed({kind:"tasks",agent:input.id});
        this.changed({kind:"conversation",target:{scope:"personal",id:""}});
      },
      conversations:target=>this.conversation(target),
      setChatApproval:input=>{
        const {scope,id,thread}=input;
        if (scope===undefined) materializeMeeting(id);
        this.approvals.change(this.store,input);
        this.changed({kind:"conversation",target:{scope,id},thread});
      },
      refreshChat:target=>this.refreshChat(target),
      delegationPage:({id,scope,thread,before})=>{
        assistant.requireChat({id,scope,thread});
        return this.store.delegations.list(thread,before);
      },
      delegationDetails:({id,scope,thread,task})=>{
        assistant.requireChat({id,scope,thread});
        return this.store.delegations.details(thread,task);
      },
      delegationResult:({id,scope,thread,task,page})=>{
        assistant.requireChat({id,scope,thread});
        return this.store.delegations.result(thread,task,page);
      },
      stopDelegation:({id,scope,thread,task,notification})=>{
        this.delegations.stop({id,scope},thread,task,notification);
      },
      incomingRunPage:input=>{
        assistant.requireChat(input);
        return this.store.threadRuns.incoming(input.thread,input.before);
      },
      openRelated:input=>{
        assistant.requireChat(input);
        const {parent,destination,run,thread}=input;
        if (thread!==parent && thread!==destination || !this.services.openRelated) throw new Error("会話を選択し直してください。");
        this.store.threadRuns.read(parent,destination,run);
        const link=assistant.chatLinks([thread===parent ? destination : parent])[0];
        if (!link) throw new Error("会話を選択し直してください。");
        return this.services.openRelated({...link.target,thread:link.thread});
      },
      stopThreadRun:input=>{
        assistant.requireChat(input);
        const {parent,destination,run,thread,notification}=input;
        if (thread!==parent && (thread!==destination || notification)) throw new Error("会話を選択し直してください。");
        this.dispatch.stop(parent,destination,run,notification);
      },
      markChatRead:input=>{
        if (assistant.markChatRead(input)) this.changed({kind:"chatRead",target:{scope:input.scope,id:input.id},thread:input.thread});
      },
      pendingChatReviews:()=>assistant.chatLinks(this.runs.reviewThreads),
      reviewTool:target=>{
        if (!target.thread) throw new Error("実行中の会話を確認してください。");
        assistant.requireChat(target);
        const direct=this.runs.chat(target)?.reviews;
        const reviews=direct?.current?.id===target.review ? direct : this.dispatch.reviewFor(target.thread);
        if (!reviews) throw new Error("この確認は終了しました。");
        reviews.decide(target.review,target.allow);
      },
      chatProgress:target=>{
        const run=this.runs.chat(target);
        if (!target.thread || run?.thread!==target.thread || !run.partial || run.controller.signal.aborted) return null;
        const page=progressPage(run.partial.attempt,run.partial.text,target.cursor);
        if (run.partial.work) page.work=run.partial.work;
        return page;
      },
      chatOperations:({id,scope,thread,attempt,before})=>{
        assistant.requireChat({id,scope,thread});
        return assistant.work.page(thread,attempt,before);
      },
      noticeWorkPage:({id,scope,thread,before})=>{
        assistant.requireChat({id,scope,thread});
        return assistant.work.notices(thread,before);
      },
      updateThread:input=>this.updateThread(input),
      placeThreads:input=>{
        const target={scope:input.scope,id:input.id};
        const blocked=this.activeThreads(target);
        for (const thread of this.store.threadRuns.blocked(target)) blocked.add(thread);
        for (const {parent} of this.store.delegations.parentThreads(target)) blocked.add(parent);
        for (const thread of this.services.pendingThreads?.(target) ?? []) blocked.add(thread);
        const changed=assistant.placeThreads(input,blocked);
        if (input.settled) for (const thread of changed) this.approvals.forget(target,thread);
        if (changed.length) {
          if (!input.settled) this.approvals.homeOpened(assistant,target);
          this.changed({kind:"conversation",target});
          if (target.scope==="agent") this.changed({kind:"tasks",agent:target.id});
        }
        return changed;
      },
      ...summaryImageRequests(this.store,this.provider,this.services.media,materializeMeeting),
      generate:async input=>{
        if (input.scope===undefined) materializeMeeting(input.id);
        const options=input.operation==="canvas" ? await prepareCanvas(this.store,this.provider,input.id,input.expected) :
          input.scope==="agent" && input.operation==="chat" ? await prepareChat(this.store,this.provider,input) : undefined;
        return this.generation.generate(input,options);
      },
      summarizeMany:input=>this.summaries.startBatch(input, (request, options) => this.generation.generate(request, options)),
      stopBatch:({runId})=>this.summaries.stopBatch(runId),
      dismissBatch:({runId})=>this.summaries.dismissBatch(runId),
      dismissSummaryTask:input=>this.summaries.dismiss(input),
      interrupt:target=>{
        const run=this.runs.chat(target);
        if (run?.runId===target.runId && run.question) {
          assistant.restarts.disarm(run.question);
          this.store.threadRuns.suppress(run.question);
        }
        this.runs.interrupt(target);
      },
    };
  }
}
