import { useContext, useRef, useState } from "react";
import { CircleAlert, RotateCcw, X } from "lucide-react";
import type { ChatClient } from "../contract/chat-window";
import { hasMaterials, isDraftAddress } from "../contract/chat-draft";
import { sameModel } from "../contract/generation-models";
import { resolveDestination } from "./reasoning";
import { chatCommand, type Agent, type ChatFailure, type ChatTarget, type ManualQuestion } from "../contract/assistant";
import type { SkillDraft } from "../contract/agents";
import type { ApprovalMode } from "../contract/tool-review";
import { workerActive } from "../contract/tasks";
import { WorkerActivity } from "./agents/WorkerActivity";
import { openResult } from "./agents/open-result";
import { ChatComposer } from "./chat/ChatComposer";
import { MessageLog } from "./chat/MessageLog";
import { NoticeHistory } from "./chat/WorkLog";
import { ThreadActivity } from "./chat/ThreadActivity";
import { RunStatus } from "./chat/RunStatus";
import { WaitingList } from "./chat/WaitingList";
import { useChatCatalog } from "./chat/ChatModel";
import { ModelCatalog } from "./model-catalog";
import { useChatQueue } from "./chat/useChatQueue";
import { useChatDraft } from "./chat/useChatDraft";
import { useNewDraftFocus } from "./chat/NewChatCommands";
import { lastChat, useChatText } from "./chat/useChatText";
import { chatPrefix } from "./chat/draft-text";
import { useDraftDirectory } from "./chat/useDraftDirectory";
import { ChatPlacement } from "./chat/window-placement";
import { ChatElsewhere } from "./chat/ChatElsewhere";
import { useConversation } from "./chat/useConversation";
import { placementMarks } from "./chat/thread-selection";
import { AgentWelcome } from "./agents/AgentWelcome";
import { requestError, translate } from "./language";
import { SkillEditor } from "./Skills";
import { ThreadBar } from "./ThreadBar";
import { ToolConfirmation } from "./ToolConfirmation";
import { WorkerStatus } from "./WorkerStatus";

type Props = ChatTarget & {api:ChatClient;changes:EventTarget;initialThread?:string;workspace?:string;windowLabel?:string;configureChat?:()=>void;agent?:Agent;
  expand?:(thread:string,position?:number)=>void;obscured?:boolean;
  position?:number;visitThread?:(id:string,position?:number)=>void;resolveThread?:(id:string)=>void;visitInbox?:()=>void};

function failureMessage({status,detail}:ChatFailure) {
  if (status==="interrupted") return translate("回答の生成中にアプリが終了しました。自動で再送はしていません。");
  if (status==="cancelled") return translate("回答の生成を中止しました。");
  return detail ? requestError(detail) : translate("回答を取得できませんでした。");
}

export function Chat({api,id,scope,changes,initialThread,position,workspace,windowLabel,configureChat,agent,visitThread,resolveThread,visitInbox,expand,obscured}:Props) {
  const composer = useRef<HTMLTextAreaElement>(null);
  const target = {id,scope};
  const prefix = chatPrefix(target,workspace);
  const [initial] = useState(()=>initialThread ?? lastChat(prefix));
  const {thread:address,editor,open,data,selected,loadError,loading,reload,paging,current} = useConversation(api,changes,target,initial,initialThread===undefined ? resolveThread : undefined,position);
  const thread=isDraftAddress(address) ? "" : address;
  const {threads,messages,workers,running,activeThread,review,failure} = data;
  const retry=failure?.retry;
  const [savingModel,setSavingModel]=useState(false);
  const [pending,setPending] = useState(false);
  const [error,setError] = useState("");
  const [learned,propose] = useState<SkillDraft>();
  const placement=useContext(ChatPlacement);
  const location={...target,thread:address ?? "",position};
  const detached=thread!==undefined && placement?.detached(location);
  const materials=useChatDraft(api,changes,{...location,thread:editor ?? ""},setError,!!detached || thread===undefined);
  const override=scope==="agent" ? undefined : materials.value.choice;
  const models=useChatCatalog(api,changes);
  const recent=thread==="" ? data.recentModel : undefined;
  const available=recent && models.catalog?.find(item=>!item.hidden && sameModel(item,recent));
  const initialModel=available && recent ? {...recent,thinking:recent.thinking && available.levels?.includes(recent.thinking) ? recent.thinking : undefined}
    : recent && !models.catalog ? undefined : data.defaultModel;
  const choice = override===undefined ? data.choice : override;
  const selectedModel=choice ?? initialModel;
  const worker = selected?.worker;
  const working = !!worker && workerActive(worker);
  const {prompt,edit,fresh,newSession,accepted,temporary}=useChatText(prefix,editor,materials,!!placement?.standalone,setError);
  const drafts=useDraftDirectory({api,changes,...target,prefix,address:editor,fail:setError,
    editor:isDraftAddress(editor) && !detached && !materials.loading ? {prompt,fresh,temporary,attached:hasMaterials(materials.value)} : undefined});
  const outbox=useChatQueue({api,id,scope,thread:detached ? undefined : thread,changes,data,fail:setError});
  const proposal=learned ?? outbox.proposal;
  const locked = pending || !!proposal || !!review || outbox.loading || materials.loading;
  useNewDraftFocus(address,composer,!locked && !!data.approval && !obscured && !detached);
  const latest = !paging.page.before;
  const visit = visitThread ?? open;
  const waiting=outbox.queue.items.length>0;
  const responding=!!thread && activeThread===thread && running;

  const stop=running && data.runId ? interrupt : undefined;
  async function interrupt() {
    const runId=data.runId;
    if (!runId || thread===undefined) return;
    if (waiting && !await outbox.pause()) return;
    await run(api.interrupt({...target,thread,runId}));
  }

  function openWorker(result:string) {
    const task = threads.find(item=>item.id===result)?.worker;
    if (task) void openResult(api,id,result,task,visit).catch(reason=>setError(String(reason)));
    else visitInbox?.();
  }
  async function run(task:Promise<unknown>) {
    setError("");
    try { await task; return true; }
    catch (reason) { setError(String(reason)); return false; }
    finally { reload(); }
  }
  async function changeApproval(mode:ApprovalMode) {
    if (address===undefined || !data.approval || pending) return;
    setPending(true);
    try { await run(api.setChatApproval({...target,thread:address,mode,previous:data.approval})); }
    finally { setPending(false); }
  }
  function destination() {
    return selectedModel && {...selectedModel,agentRevision:agent?.revision,accountRevision:data.accountRevision,
      memoryRevision:agent ? data.memoryRevision : undefined};
  }
  async function send(request:ManualQuestion,steer:boolean) {
    const command=chatCommand(request.prompt);
    const learning=command==="learn";
    outbox.dismiss();
    const expected=destination();
    const submission={...request,choice:selectedModel,expected};
    async function wait(reason?:string) {
      if (!expected || !thread || thread!==request.thread) return false;
      const item={id:crypto.randomUUID(),request:{...submission,thread,expected}};
      if (!await outbox.add(item,steer,reason)) return false;
      setError("");
      accepted();
      if (!latest) open(thread);
      return true;
    }
    setPending(true);
    setError("");
    try {
      if (responding || waiting || command==="compact" || learning && thread) return await wait();
      if (learning) return await run(api.learn({...target,thread:request.thread,prompt:prompt.trimStart(),expected,choice:selectedModel}).then(propose));
      const result=await api.sendChat(thread==="" ? {...submission,draft:address,initialApproval:data.approval} : submission);
      accepted();
      open(result);
      resolveThread?.(result);
      return true;
    } catch (reason) {
      if (request.freshSession && thread) return await wait(String(reason));
      setError(String(reason));
      return false;
    } finally { setPending(false); reload(); }
  }
  const modelBusy=scope==="agent" && (savingModel || !current);
  const canRetry=!modelBusy && !!selectedModel && !!resolveDestination(selectedModel,models.catalog);
  async function retryQuestion() {
    if (pending || !thread || !retry || !canRetry) return;
    setPending(true);
    try { await run(api.retryChat({...target,thread,...retry,choice:selectedModel,expected:destination()})); }
    finally { setPending(false); }
  }
  const shelf={target,threads,agentThread:data.agentThread,selected,drafts,open:visit,error:loadError};
  if (detached && placement) return <ChatElsewhere {...shelf} disabled={!!obscured}
    focus={()=>placement.open(location)} reclaim={()=>placement.reclaim(location)}/>;
  const moveWindow=placement && thread!==undefined ? ()=>placement.standalone ? placement.reclaim(location) : placement.open(location) : undefined;
  const newChat=thread==="" && scope!=="agent" && !messages.length && !data.noticeWork && !proposal && !review;
  return <ModelCatalog.Provider value={models}><section className="details chat" data-unsaved={locked || !!error || running || waiting || undefined}>
    <ThreadBar key={`bar:${address}`} api={api} {...shelf} disabled={locked || !!obscured} running={running} focusEmpty={()=>composer.current?.focus()}
      standalone={placement?.standalone} moveWindow={moveWindow} windowLabel={windowLabel}
      expand={expand && address!==undefined ? ()=>expand(address,paging.page.match) : undefined}
      move={row=>run(api.placeThreads({...target,threads:placementMarks([row]),settled:!row.settled}))}
      update={change=>run(api.updateThread({...target,...change}))}/>
    {worker && !selected?.archived && <WorkerStatus key={worker.id} api={api} agent={id} worker={worker} disabled={running || pending}
      latest={latest && !!messages.length}/>}
    {!newChat && <MessageLog key={`log:${thread}`} api={api} target={target} thread={thread} agent={agent} messages={messages}
      selected={selected} delegations={data.delegations}
      streaming={responding && !data.compacting && data.runId ? {runId:data.runId,started:data.started} : undefined}
      paging={obscured ? {...paging,receipt:undefined} : paging} loading={loading}>
      {agent && !messages.length && !data.noticeWork && (thread === "" || selected && !worker && !selected.archived && !loading && !running) && <AgentWelcome agent={agent}
        canSuggest={!prompt && !locked} suggest={text=>{edit(text);composer.current?.focus();}}/>}
      {visitInbox && <WorkerActivity workers={workers ?? []} open={openWorker} inbox={visitInbox} busy={locked}/>}
      {thread && !!data.incomingRuns?.items.length && <ThreadActivity api={api} address={location} latest={data.incomingRuns}/>}
      {thread && agent && data.noticeWork && <NoticeHistory api={api} address={location} agent={agent} latest={data.noticeWork}/>}
    </MessageLog>}
    {running && data.runId && <RunStatus key={data.runId} agent={latest && !data.compacting ? undefined : agent?.name} agentTurn={data.agentTurn}
      started={agent && latest && !data.compacting ? undefined : data.started}
      waiting={data.waitingForModel} reviewing={data.reviewing} compacting={data.compacting}/>}
    {data.atCapacity && !selected?.archived && <div className="chat-running" role="status">{translate("ほかの会話の回答を待ってから送信してください。")}</div>}
    {outbox.unchanged && <div className="chat-running" role="status">{translate("圧縮できる新しい会話はありません。")}
      <button onClick={outbox.dismiss} aria-label={translate("閉じる")}><X/></button></div>}
    {failure && latest && <div className="chat-failure" data-status={failure.status} role="alert"><CircleAlert/><div>{failureMessage(failure)}
      <small>{retry || selected?.archived ? translate("質問は履歴に保存されています。") : translate("実行結果と添付・許可を確認し、必要なら新しい質問として送ってください。")}</small></div>
      {retry && !selected?.archived && <button disabled={locked || running || data.atCapacity || working || !canRetry} onClick={retryQuestion}><RotateCcw/>{scope ? translate("再試行") : translate("会議の内容と再送")}</button>}
    </div>}
    {!latest && thread && outbox.blocked && <div className="chat-failure" role="alert"><CircleAlert/>
      <div>{translate("直近の質問に回答できなかったため、送信を保留しています。")}</div>
      <button onClick={()=>open(thread)}>{translate("最新の発言")}</button>
    </div>}
    {loadError && <div className="chat-failure" role="alert"><div>{loadError}</div><button onClick={reload}>{translate("再試行")}</button></div>}
    {data.greetingStatus==="pending" && thread && <div className="chat-running" role="status">
      {translate("最初のメッセージは待機中です。先に話しかけると取り消します。")}
      <button onClick={()=>void run(api.cancelGreeting({id,thread}))}>{translate("予約を取り消す")}</button>
    </div>}
    {data.greetingStatus==="changed" && <p role="status" className="chat-disclosure">{translate("設定または会話が変わったため、最初のメッセージは依頼しませんでした。")}</p>}
    {data.greetingStatus==="failed" && <p role="status" className="chat-disclosure">{translate("最初のメッセージを取得できませんでした。ここから直接話しかけられます。")}</p>}
    {error && <p role="alert">{error}</p>}
    {selected?.archived && scope==="personal" && !placement?.standalone && !expand &&
      <button className="quiet" disabled={locked || running || !!selected.activity}
        onClick={()=>void run(api.updateThread({...target,thread:selected.id,archived:false}))}>{translate("復元")}</button>}
    <WaitingList outbox={outbox} running={running} catalog={models.catalog}/>
    {temporary && <small role="status" className="chat-disclosure">{translate("保存領域に書き込めません。下書きはアプリ終了まで保持します。")}</small>}
    {review && thread ? <ToolConfirmation key={review.id} request={review} noticeModel={data.agentTurn==="notice" ? data.agentTurnModel : undefined}
        stop={stop} decide={allow=>run(api.reviewTool({...target,thread,review:review.id,allow}))}/>
      : proposal ? <SkillEditor api={api} initial={proposal} done={saved=>{
          if (learned) {propose(undefined);if (saved) edit("");}
          else void outbox.change({action:"finishProposal"});
        }}/>
      : !selected?.archived && <ChatComposer key={`compose:${editor}`} models={models} api={api} target={target} agent={agent} changes={changes} thread={thread} newChat={newChat}
        field={composer} fresh={fresh} newSession={newSession} prompt={prompt} edit={edit} fail={setError} send={send} configure={configureChat}
        stop={stop}
        approval={data.agentTurn || worker || selected?.settled ? undefined : data.approval}
        workerLimit={data.workerLimit} changeApproval={changeApproval}
        previousModel={override !== undefined ? data.choice : undefined}
        modelBusy={modelBusy}
        changeModel={async choice=>{
          if (scope!=="agent") return materials.change({action:"model",choice});
          if (savingModel || !current) return false;
          setSavingModel(true);
          try { return await run(api.saveAgentModels({id,unattended:{expected:data.choice ?? null,choice}})); }
          finally { setSavingModel(false); }
        }}
        defaultModel={initialModel} choice={choice ?? undefined} materials={materials} atCapacity={data.atCapacity} calendarEnabled={data.calendarEnabled}
        pending={pending || outbox.loading || materials.loading || !data.approval || !!thread && !selected} running={running} working={working} waiting={waiting}
        canCompact={!!data.canCompact} responding={responding} steering={outbox.steeringAvailable} mode={data.followUp ?? "queue"}/>}
    {!latest && <small className="chat-disclosure">{translate("モデルには現在のセッションの直近40件までを送ります。")}</small>}
  </section></ModelCatalog.Provider>;
}
