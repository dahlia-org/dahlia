import { notifyObserver } from "./notify-observer";
import type { WorkspaceChange } from "../contract/workspace";
import type { AssistantRequests, Generation } from "../contract/assistant";
import type { AIPreferences } from "../contract/ai-preferences";
import { SummaryCanceled, type SummaryTasks } from "./summary-tasks";
import { harnessName, type AssistantProvider, type ProviderRuntime } from "../contract/provider";
import type { DeliveryOptions } from "./chat-delivery";
import type { AssistantRuns } from "./assistant-runs";
import { chatSteering } from "./chat-steering";
import { recoveryBinding } from "./chat-recovery";
import { readProfile } from "../platform/profile";
import type { ChatFileSession } from "./chat-file-access";
import type { WebSessionFactory } from "./web-access";
import type { Media } from "../platform/media";
import { sameChoice } from "../contract/agent-model";
import { defaultChatModel, defaultModel, summaryPlan, withSummaryModel } from "../contract/generation-models";
import { summaryGeneration } from "./summary-generation";
import { MeetingReadBudget, meetingSearch, type MeetingSearchStore } from "./meeting-tools";
import { allowsUnboundServices, chatToolPolicy } from "../contract/agent-tools";
import type { MeetingErrors } from "./meeting-errors";
import { ToolReviews } from "./tool-reviews";
import { mcpPages } from "./mcp-pages";
import type { ChatApprovals } from "./chat-approval";
import type { WorkerWaits } from "./worker-waits";
import type { WorkerChannel } from "./worker-steering";
import type { Delegations } from "./delegations";
import { chatTools } from "./chat-tools";
import { connectedTools } from "./connected-tools";
import type { connections } from "./connections";
import { chatDelta, trackChatTools } from "./chat-operations";
import type { ThreadDispatch } from "./thread-actions/dispatch";
import type { CalendarSourceFactory } from "./calendar-actions/tools";
import type { SettingServices } from "./settings-actions/tools";
import { generationContext } from "./generation-context";
import type { Store } from "../storage/store";
import { resolveReferences } from "./references";
import { canvasSource } from "../contract/canvas";
import { requireCanvas, saveCanvas, validateBoard } from "./canvas-board";

export type GenerationStore = MeetingSearchStore & Pick<Store,
  "assistant"|"preferences"|"tasks"|"threadRuns"|"delegations"|"details"|"requireMeeting"|"imageBytes"|"shots">;

export type GenerationServices = {
  summarySaved?:(id:string,current:string,email:string,runId:string,driveRevision:number)=>void;
  connections?:ReturnType<typeof connections> & {environment:()=>Promise<Record<string,string>>};
  openMcpPage?:(url:string)=>boolean;
  web?:WebSessionFactory;
  files?: () => ChatFileSession | undefined;
  errors: MeetingErrors;
  settings?: SettingServices;
  calendar?: CalendarSourceFactory;
  workerStopped?: (id:string) => void;
  workerChannel?:WorkerChannel;
  canvasState?: (id: string) => {canvasThread?: string; canvasRunning?: boolean; canvasRecording?: string};
  media: Pick<Media, "preview">;
};

type GenerationOptions = Partial<DeliveryOptions> & {
  batchSignal?: AbortSignal;
  driveRevision?:number;
  settings?: AIPreferences;
};

type Context = {
  store:GenerationStore;
  provider:AssistantProvider & Pick<ProviderRuntime,"models">;
  changed:(change:WorkspaceChange)=>void;
  services:GenerationServices;
  runs:AssistantRuns;
  approvals:ChatApprovals;
  summaries:Pick<SummaryTasks,"track">;
  workerWaits:WorkerWaits;
  delegations:Delegations;
  dispatch:ThreadDispatch;
  updateThread:(input:AssistantRequests["updateThread"]["params"])=>void;
};

export function assistantGeneration(dependencies:Context) {
  const {store,provider,changed,services,runs,approvals,summaries,workerWaits,delegations,dispatch,updateThread}=dependencies;
  const failureDetails = new Map<string,string>();

  function validateRequest(input:Generation,options:GenerationOptions) {
    const {id,scope,operation,external,searchMeetings}=input;
    const {accepted,share}=options;
    const canvas = scope === undefined && services.canvasState?.(id);
    if (options.createCanvas && (canvas && (canvas.canvasRecording || canvas.canvasRunning) || runs.document(id) || runs.creatingCanvas(id))) {
      throw new Error("生成が進行中です。");
    }
    if (operation==="canvas" && runs.creatingCanvas(id)) throw new Error("生成が進行中です。");
    if (canvas && canvas.canvasRunning && (operation === "canvas" || (input.thread && input.thread === canvas.canvasThread))) {
      throw new Error("ライブ Canvas の生成が進行中です。");
    }
    if (external !== undefined && (!accepted || operation !== "chat" || !external)) throw new Error("外部ツールは手動のチャット専用です。");
    if (input.followTranscript !== undefined && (!accepted || !options.beforeSend || share || options.retry || options.createCanvas)) {
      throw new Error("確定発話の追加読み取りは会議チャットでのみ許可できます。");
    }
    const organizing=searchMeetings==="recentProjects";
    if (organizing && (!accepted || !options.beforeSend || share || options.retry || options.images)) throw new Error("新しい個人チャットで整理を開始してください。");
    return organizing;
  }

  async function generate(input: Generation, options: GenerationOptions = {}) {
    const {id, scope, operation, base, references, searchMeetings, external} = input;
    const driveRevision=options.driveRevision ?? store.preferences.summaryDriveRevision;
    const {batchSignal, settings:saved = store.preferences.chatSettings(), accepted, share} = options;
    const {assistant,documents,library} = store;
    const target = {id,scope};
    const organizing=validateRequest(input,options);
    const settings = withSummaryModel(saved,input.model);
    const choice = options.choice;
    const selected = operation==="summary" ? summaryPlan(settings).primary :
      choice ?? (operation==="chat" ? defaultChatModel(settings) : defaultModel(settings));
    if (harnessName(selected)!=="Pi") throw new Error("Pi のモデルを選び直してください。");
    const context = generationContext(store,input,choice ? {...settings,...defaultModel(choice)} : settings,{
      share,retry:options.retry?.position,display:services.settings?.language(),
    });
    const {completion, source, skills, dialogueRevision, memoryRevision, agent, worker} = context;
    const revision = options.images ? undefined : dialogueRevision;
    const policy=chatToolPolicy(agent,worker);
    if (external && !allowsUnboundServices(policy)) throw new Error("この Bot では外部ツールを利用できません。");
    const controller=new AbortController();
    const signal = batchSignal ? AbortSignal.any([controller.signal, batchSignal]) : controller.signal;
    const notify = () => changed(operation === "chat" ? {kind:"conversation", target,thread} : {kind:"status", id});
    const reviews = new ToolReviews(signal, notify);
    const manual=!!accepted && !share && !options.createCanvas;
    const externalAccess = external && reviews.external(external);
    if (externalAccess && manual && !agent && options.beforeSend) {
      externalAccess.interactiveMcp=true;
      if (services.openMcpPage) externalAccess.page=mcpPages(externalAccess,reviews,signal,options.beforeSend,services.openMcpPage);
    }
    const fromDraft=operation==="chat" && manual && !input.thread;
    if (fromDraft) approvals.checkDraft(target,options.initialApproval,options.draft);
    const prepared=harnessName(selected)==="Pi" && operation==="chat" && manual && !settings.profilePath && settings.continueAfterRestart && provider.connectionId
      ? completion(settings.profile) : undefined;
    const recentChanged=scope!=="agent" && manual && choice && !sameChoice(choice,store.preferences.recentChatModel() ?? null);
    const run=runs.begin(input,{controller,createCanvas:options.createCanvas,accept:operation==="chat" ? ()=>assistant.acceptQuestion(input,{
      revision,choice,retry:options.retry,images:options.images,manual,draft:options.draft,
      restart:prepared && recoveryBinding(input,provider.connectionId,{...prepared,thinking:selected.thinking},{agentRevision:agent?.revision,memoryRevision}),
    }) : undefined});
    const {question,thread}=run;
    let savedDocument = false;
    return runs.execute(run,async()=>{
      const summary = operation === "summary" ? summaries.track(run, signal, !!batchSignal) : undefined;
      let actions: Awaited<ReturnType<typeof chatTools>> | undefined;
      let mcp:Awaited<ReturnType<typeof connectedTools>>|undefined;
      let usedMcp=false;
      try {
        if (question && thread) {
          const transferred=fromDraft && approvals.acceptDraft(target,thread,options.draft);
          approvals.homeOpened(assistant,target,!input.thread && !fromDraft ? thread : undefined);
          if (transferred) changed({kind:"conversation",target,thread:options.draft ?? ""});
        }
        if (thread && question && accepted && !share && options.beforeSend) {
          reviews.policy=approvals.policy(store,target,thread,options.beforeSend);
        }
        run.reviews=reviews;
        run.partial=question && {attempt:question.attempt, text:""};
        run.steering=question && accepted && !share && !external && !searchMeetings && !input.followTranscript ? chatSteering(store,provider,question,{
          ...selected,agentRevision:agent?.revision,memoryRevision,accountRevision:provider.accountRevision,
        },signal,notify) : undefined;
        const {partial,steering}=run;
        const manualChat=accepted && thread && !external && !share && operation==="chat";
        const calendar=manualChat ? services.calendar?.() : undefined;
        const files=manualChat && !agent && !organizing && !options.createCanvas ? services.files?.() : undefined;
        if (question && recentChanged) changed({kind:"recentChatModel"});
        if (question) accepted?.(question.thread);
        if (options.createCanvas) changed({kind:"status",id});
        if (fromDraft && question && options.draft!==undefined) {
          changed({kind:"conversation",target,thread:question.thread,resolvedDraft:options.draft});
        } else notify();
        const budget = new MeetingReadBudget();
        const search = searchMeetings===true || searchMeetings==="withCanvas" ? meetingSearch(store, signal, {
          budget, policy, current:agent && (()=>assistant.agent(agent.id).revision===agent.revision),
        }) : undefined;
        const summarize = source && summaryGeneration({store,id,base:base!,settings,model:input.model,signal,selection:input.imageSelection,
          runtime:provider,media:services.media,context,source,background:!!options.settings,progress:summary?.progress});
        const profile = share ? "" : settings.profilePath ? await readProfile(settings.profilePath, signal) : settings.profile;
        signal.throwIfAborted();
        if (settings.profilePath && references?.length) resolveReferences(store,references,thread);
        if (scope === undefined && library.metadata(id).trashed) throw new Error("会議はゴミ箱にあります。");
        if (summarize) {
          const saved = await summarize(profile);
          savedDocument = true;
          services.errors.clear(id, "summary");
          notifyObserver("Summary export",()=>services.summarySaved?.(id,saved,settings.summaryDriveEmail,run.runId,driveRevision));
          return saved;
        }
        if (operation==="canvas" && base) await validateBoard(documents.read({id,kind:"canvas"}));
        signal.throwIfAborted();
        const request = agent && !worker ? completion(profile,undefined,thread) : prepared ?? completion(profile);
        const registry=services.connections;
        const route=selected.provider==="Pi" && registry?.models().find(row=>row.id===selected.model && row.harness==="Pi");
        actions = manualChat && thread && question ? await chatTools({
          store,agent,thread,defaults:store.preferences.read(),signal,reviews,search,organizing,createCanvas:options.createCanvas,changed,stopped:services.workerStopped,
          budget, files, web:services.web, includeCanvas:searchMeetings==="withCanvas",followTranscript:input.followTranscript,
          waits:workerWaits,attempt:question.attempt,delegations,workerChannel:services.workerChannel,
          dispatch,waiting:()=>runs.reviewThreads,updateThread,
          runtime:provider,settings:services.settings,calendar,selected,calendarRoute:route || undefined,
          target,beforeSend:options.beforeSend,
        }) : undefined;
        let tools=actions?.tools ?? search;
        const checkDestination=()=>{
          options.beforeSend?.();
          if (!options.beforeSend && agent && (store.preferences.memoryRevision()!==memoryRevision || assistant.agent(agent.id).revision!==agent.revision)) {
            throw new Error("送信先が変わりました。モデルと会話を確認してください。");
          }
        };
        checkDestination();
        if (options.createCanvas) requireCanvas(store,id,null);
        if (manual && operation==="chat" && thread && (!agent || assistant.directConversation(agent.id,thread)) && !organizing && !input.followTranscript && registry && allowsUnboundServices(policy)) {
          mcp=await connectedTools(registry,"Pi",tools,reviews,signal,checkDestination,registry.environment,{
            beforeReview:()=>{if (question) assistant.restarts.disarm(question);},
            beforeCall:()=>{
              if (question) assistant.beforeExternalTool(question);
              usedMcp=true;
            },
          });
          tools=mcp.tools;
        }
        const body = await provider.complete({
          ...request,
          beforeSend:()=>{
            checkDestination();
            if (options.createCanvas && !actions?.used()) requireCanvas(store,id,null);
            share?.validate();
            if (references?.length) resolveReferences(store,references,thread);
            if (operation==="canvas" && (documents.current({id,kind:"canvas"})!==base || library.metadata(id).trashed)) {
              throw new Error("会議または Canvas が変更されました。もう一度実行してください。");
            }
          },
          onWaiting:runs.waitingStatus(run,notify),
          images:options.images?.map(bytes=>Buffer.from(bytes).toString("base64")),
          thinking:selected.thinking,
          system:actions?.instructions ? `${request.system}\n${actions.instructions}` : request.system,
          cwd: scope === "agent" ? assistant.home(id).path : undefined,
          tools:tools && partial && thread ? trackChatTools(assistant.work,thread,partial,tools,signal) : tools,
          external:externalAccess,
          registerReviewer:reviews.policy ? reviews.registerReviewer : undefined,
        }, signal, partial ? chatDelta(assistant.work,thread,partial,signal) : undefined, steering?.register);
        signal.throwIfAborted();
        if (scope === undefined && library.metadata(id).trashed) throw new Error("会議はゴミ箱にあります。");
        if (operation === "chat") {
          const saved = assistant.finishQuestion(target, question!, body, usedMcp || actions?.used() ? undefined : revision);
          assistant.skills.recordUsage(skills);
          return saved;
        }
        const saved = await saveCanvas(store,{id,kind:"canvas",body:canvasSource(body),base:base!},request.model,()=>signal.throwIfAborted());
        savedDocument = true;
        return saved.current!;
      } catch (reason) {
        if (summary && signal.aborted) throw new SummaryCanceled();
        if (question) {
          store.threadRuns.suppress(question);
          assistant.failQuestion(question,signal.aborted,usedMcp || !!actions?.used());
          if (!signal.aborted) {
            failureDetails.set(question.attempt,String(reason));
            if (failureDetails.size>20) failureDetails.delete(failureDetails.keys().next().value!);
          }
        }
        throw reason;
      } finally {
        await mcp?.close();
        summary?.finish(savedDocument);
      }
    },()=>{
      if (options.createCanvas) changed({kind:"status",id});
      delegations.refresh();
      dispatch.refresh();
      if (savedDocument) changed({kind:operation === "canvas" ? "canvas" : "content", id});
      else notify();
    });
  }

  return {generate, failureDetail:(attempt:string)=>failureDetails.get(attempt)};
}
