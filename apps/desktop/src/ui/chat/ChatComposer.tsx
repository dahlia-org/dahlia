import { useContext, useEffect, useLayoutEffect, useRef, useState, type RefObject } from "react";
import { ArrowUp, Cable, ListPlus, NotebookText, Radio, RefreshCw, SlidersHorizontal, Square, X } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { FollowUpMode } from "../../contract/ai-preferences";
import { chatCommand, type Agent, type ChatTarget, type ManualQuestion } from "../../contract/assistant";
import { allowsMeetingTool, allowsUnboundServices, availableMeetingTools, chatToolPolicy } from "../../contract/agent-tools";
import { meetingAccessDescription } from "../meeting-access";
import type { ModelChoice } from "../../contract/provider";
import { sameModel } from "../../contract/generation-models";
import { destinationLabel, resolveDestination } from "../reasoning";
import { ChatModel, type useChatCatalog } from "./ChatModel";
import { ApprovalPanel, ApprovalPicker } from "./ApprovalPicker";
import { AutoReviewDialog } from "../AutoReviewDialog";
import { ComposerAdd } from "./ComposerAdd";
import type { ApprovalMode } from "../../contract/tool-review";
import { ImageAttachments } from "./ChatImages";
import { useImageDraft } from "./useImageDraft";
import { QuestionField } from "./QuestionField";
import { PluginInsertion, usePluginCommands } from "./PluginCommands";
import type { PluginCommand } from "../../contract/chat-plugins";
import { NewChat, ProjectScope } from "./NewChat";
import { canSteer, followUpMode } from "../../contract/chat-queue";
import { useCommandKey } from "./useCommandKey";
import { ServicePicker } from "../ExternalTools";
import { useExternalService } from "../useExternalService";
import { ChatReferences } from "./ChatReferences";
import type { DraftController } from "./useChatDraft";
import { useSkills } from "../Skills";
import { translate } from "../language";
import { observeWorkspace } from "../workspace-changes";

type Props = {
  api:ChatClient; changes:EventTarget; target:ChatTarget; agent?:Agent; thread?:string;
  field:RefObject<HTMLTextAreaElement | null>; prompt:string; edit:(value:string)=>void; fail:(reason:string)=>void;
  pending:boolean; running:boolean; working:boolean; atCapacity?:boolean; configure?:()=>void;
  defaultModel?:ModelChoice; choice?:ModelChoice; materials:DraftController; calendarEnabled?:boolean; newChat:boolean;
  modelBusy?:boolean; previousModel?:ModelChoice; changeModel:(choice:ModelChoice|null)=>Promise<boolean>;
  models:ReturnType<typeof useChatCatalog>;
  fresh:boolean; newSession:(value:boolean)=>void; canCompact:boolean;
  waiting:boolean; responding:boolean; steering:boolean; mode:FollowUpMode;
  approval?:ApprovalMode; workerLimit?:ApprovalMode; changeApproval:(mode:ApprovalMode)=>Promise<void>;
  send:(request:ManualQuestion,steer:boolean)=>Promise<boolean>;
  stop?:()=>Promise<void>;
};

export function ChatComposer({api,changes,target,agent,thread,field,prompt,edit,fail,pending,running,working,configure,send,defaultModel,choice,materials,fresh,newSession,calendarEnabled,newChat,
  models,modelBusy,previousModel,changeModel,waiting,responding,steering,mode,canCompact,atCapacity,approval,workerLimit,changeApproval,stop}:Props) {
  const [stopping,setStopping]=useState(false);
  const [reviewOpen,setReviewOpen]=useState(false);
  const shareApproval=useContext(ApprovalPanel)?.[1];
  const attached=materials.value.references;
  const [picking,setPicking] = useState(false);
  const [search,setSearch] = useState<ManualQuestion["searchMeetings"]>(false);
  const [follow,setFollow] = useState(false);
  const organizing=search==="recentProjects";
  const {choices,refresh} = useSkills(api,fail);
  const plugins = usePluginCommands(api,changes,fail);
  const [plugin, preview] = useState<{command:PluginCommand; viaSlash:boolean}>();
  const policy = chatToolPolicy(agent,!!workerLimit);
  const meetingTools = availableMeetingTools(policy);
  const canSearch = meetingTools.length > 0;
  const action=chatCommand(prompt);
  const learning=action==="learn";
  const compacting=action==="compact";
  const textOnly=learning || compacting;
  const servicesAllowed=allowsUnboundServices(policy);
  const services=useExternalService(api,servicesAllowed && !textOnly && !organizing);
  const external=services.value;
  const canFollow=!target.scope && !action && !external && !services.blocked;
  const followTranscript=canFollow && follow || undefined;
  const inputDisabled = pending || thread===undefined;
  const modeForChat=workerLimit ? undefined : approval;
  useLayoutEffect(()=>{
    if (!shareApproval || target.scope!=="agent" || !modeForChat) return;
    shareApproval({mode:modeForChat,disabled:inputDisabled,change:changeApproval,openReview:()=>setReviewOpen(true)});
    return ()=>shareApproval(undefined);
  },[shareApproval,target.scope,target.id,thread,modeForChat,inputDisabled]);
  const disabled = inputDisabled || (running && !responding) || working;
  const posting=useRef(false);
  const reverse=useCommandKey(responding);
  const available=steering && !services.blocked && canSteer({...target,prompt,external,followTranscript,searchMeetings:search,freshSession:fresh || undefined});
  const steer=followUpMode(mode,reverse,available)==="steer";
  const pictures = useImageDraft(materials,inputDisabled || textOnly || organizing);
  const destination = choice ?? defaultModel;
  const chooseBot=target.scope==="agent" && !destination && !!models.catalog?.length;
  const unresolved=destination && !resolveDestination(destination,models.catalog);
  const sendLabel=working ? translate("タスクの終了待ち") : learning ? translate("手順の提案を依頼") : compacting ? translate("会話を圧縮") : target.scope ? translate("質問を送信") : translate("会議の内容と質問を送信");
  const hasImages = !!pictures.images.length;
  const blocked = disabled || !!modelBusy || unresolved || services.blocked || !!atCapacity || pictures.preparing || !!pictures.error || picking || ((textOnly || organizing) && (fresh || !!attached.length || hasImages)) ||
    (compacting && !canCompact) || (hasImages ? !destination : !prompt.trim() && !attached.length);
  useEffect(()=>observeWorkspace(changes,change=>{if (change.kind==="skills") refresh();}),[changes]);

  function resetPermissions() {
    setPicking(false);
    setSearch(false);
    setFollow(false);
    services.reset();
  }
  function command(name:string) {
    const text = prompt.replace(/^\s*\/\S*(?:\s|$)/,"");
    if (name==="/clear") {
      newSession(true);
      edit(text);
    } else edit(`${name} ${text}`);
    resetPermissions();
    field.current?.focus();
  }
  async function submit(opposite=false) {
    if (inputDisabled || posting.current) return;
    if (/^\/clear(?:\s|$)/.test(prompt.trimStart())) { command("/clear"); return; }
    if (!destination) return chooseBot ? field.current?.closest("form")?.querySelector<HTMLButtonElement>(".chat-model")?.click() : configure?.();
    if (blocked) return;
    const references = attached.length ? attached.map(({source,preview})=>({...source,digest:preview.digest})) : undefined;
    const images = hasImages && destination ? {provider:destination.provider,model:destination.model,jpegs:pictures.images} : undefined;
    const question = prompt.trim() ? prompt : hasImages ? translate("添付画像について教えてください。") : translate("参照した内容の要点を教えてください。");
    posting.current=true;
    try {
      const saved = await send({...target,thread:thread || undefined,prompt:question,references,images,external:textOnly ? undefined : external,
        followTranscript,searchMeetings:!textOnly && canSearch && search || undefined,freshSession:fresh || undefined},followUpMode(mode,opposite,available)==="steer");
      if (saved) {
        resetPermissions();
        if (!textOnly && (attached.length || hasImages || materials.value.choice!==undefined)) await materials.change({action:"clear"});
        field.current?.focus();
      }
    } finally { posting.current=false; }
  }
  function editQuestion(value:string) {
    if (chatCommand(value)) setFollow(false);
    if (organizing && (!value.trim() || value.trimStart().startsWith("/"))) setSearch(false);
    edit(value);
  }
  return <>
    {newChat && <NewChat personal={target.scope==="personal"} calendar={calendarEnabled} setup={!destination}
      available={!disabled && !services.blocked && !external && !search && !prompt && !fresh && !attached.length && !hasImages && !pictures.preparing && !pictures.error && !picking}
      choose={(text,action)=>{
        if (action==="organize") setSearch("recentProjects");
        edit(text);
        if (action==="review" && target.scope==="personal") setPicking(true);
        else field.current?.focus();
      }}/>}
    {plugin && <PluginInsertion api={api} command={plugin.command} prompt={plugin.viaSlash ? "" : prompt} disabled={inputDisabled} close={() => preview(undefined)}
      insert={text => {
        resetPermissions();
        editQuestion(text);
        preview(undefined);
        requestAnimationFrame(() => { field.current?.focus(); field.current?.setSelectionRange(text.length,text.length); });
      }}/>}
    <form className="composer" {...pictures.events} data-dragging={pictures.dragging || undefined}
    data-unsaved={!!attached.length || hasImages || pictures.preparing || undefined} onSubmit={event=>{event.preventDefault();void submit();}}>
    {!learning && previousModel && destination && !sameModel(previousModel,destination) &&
      <div className="model-switch" role="status">
        <bdi>{destinationLabel(previousModel,models.catalog)}</bdi> → <strong><bdi>{destinationLabel(destination,models.catalog)}</bdi></strong>
      </div>}
    {fresh && <div className="fresh-session" role="status"><RefreshCw/><span>{textOnly ? translate("このコマンドを使うにはセッションの切り替えを取り消してください。")
      : translate("次の質問から新しいセッションを開始します。これまでの発言は送りません。")}</span>
      <button className="quiet" type="button" disabled={pending} onClick={()=>newSession(false)} aria-label={translate("新しいセッションを取り消す")}><X/></button></div>}
    {organizing && <ProjectScope disabled={disabled} cancel={()=>{setSearch(false);field.current?.focus();}}/>}
    {followTranscript && <button type="button" className="composer-grant follow-transcript" disabled={inputDisabled}
      aria-label={translate("新しい発話の読み取りを取り消す")} onClick={()=>{setFollow(false);field.current?.focus();}}>
      <Radio/>{translate("今回のみ · 新しい確定発話を含む")}<X/>
    </button>}
    {!textOnly && !organizing && search && canSearch && <button type="button" className="composer-grant meeting-grant" disabled={inputDisabled}
      aria-label={translate("全会議の読み取りを取り消す")} onClick={()=>{setSearch(false);field.current?.focus();}}>
      <NotebookText/>{search==="withCanvas" ? translate("今回のみ · 全会議とキャンバス") : translate("今回のみ · 全会議")}<X/>
    </button>}
    {(external || services.blocked) && <button type="button" className="composer-grant service-grant" disabled={inputDisabled}
      data-blocked={services.blocked} aria-description={external ? `${external.service} · ${external.host}` : translate("選択を解除")}
      onClick={()=>{services.choose();field.current?.focus();}}>
      <Cable/><bdi>{external?.service ?? translate("接続の確認が必要です")}</bdi><X aria-label={translate("選択を解除")}/>
    </button>}
    <QuestionField field={field} disabled={inputDisabled} prompt={prompt} meeting={!target.scope} skills={choices} plugins={plugins} preview={command => preview({command,viaSlash:true})}
      edit={editQuestion} command={command} send={submit} canCompact={canCompact && !fresh}/>
    <ImageAttachments draft={pictures} disabled={inputDisabled} textOnly={textOnly || organizing} destination={destination && destinationLabel(destination,models.catalog)}/>
    <ChatReferences thread={thread} meetings={!!target.scope} disabled={disabled} api={api} items={attached} change={references=>materials.change({action:"references",references})} expanded={picking} toggle={setPicking} removeOnly={textOnly || organizing}/>
    {learning && !destination && <small>{translate("チャット入力欄でモデルを選択してください。")}</small>}
    {learning && <small>{translate("入力と現在のセッションの直近40件までを送ります。スキルは確認後に保存されます。")}</small>}
    {compacting && <small role="status">{canCompact ? translate("前の要約とその後の発言を最大40件送ります。元の履歴は残り、次の質問から要約を使います。") : translate("回答のある会話で使えます。")}</small>}
    <div className="composer-actions">
    {!organizing && <ComposerAdd pictures={pictures} references={attached.length} meetings={!!target.scope} pick={()=>setPicking(true)}
      discard={!thread && !prompt && !fresh && !attached.length && !hasImages && !pictures.preparing && materials.value.choice
        ? ()=>void materials.change({action:"model",choice:null}) : undefined}
      disabled={disabled} inputDisabled={inputDisabled} textOnly={textOnly} canCompact={canCompact && !fresh}
      skills={choices} refresh={refresh} plugins={plugins} command={command} preview={command=>preview({command,viaSlash:false})}>
      {canFollow && <label className="transcript-permission"><input type="checkbox" checked={follow} disabled={disabled} onChange={event=>setFollow(event.target.checked)}/>
        {translate("この会議の新しい発話も読み取る")}<small>{translate("今回の回答中に限り、送信後に確定した発話もモデルに送れます。回答を停止すると読み取りも止まります。")}</small></label>}
      {target.scope && (canSearch ? <label><input type="checkbox" checked={!!search} disabled={disabled} onChange={event=>setSearch(event.target.checked)}/>
        {translate("今回だけ全会議の読み取りを許可")}<small>{meetingAccessDescription(meetingTools)}
          {!external && allowsMeetingTool(policy,"get_meeting_transcript") && translate("（回答中に確定する発話を含む）")}</small></label>
        : <small>{translate("この Bot は会議検索を利用できません。")}</small>)}
      {target.scope && canSearch && search && allowsMeetingTool(policy,"get_meeting_canvas") && <label>
        <input type="checkbox" checked={search==="withCanvas"} disabled={disabled} onChange={event=>setSearch(event.target.checked ? "withCanvas" : true)}/>
        {allowsMeetingTool(policy,"update_meeting_canvas") ? translate("キャンバスの読み取りと更新も許可") : translate("キャンバスの読み取りも許可")}
      </label>}
      {followTranscript ? <small>{translate("外部 MCP を使うには、新しい発話の読み取りを取り消してください。")}</small>
        : servicesAllowed ? <ServicePicker picker={services} disabled={disabled} interactive={target.scope!=="agent"}/>
        : <small>{translate("Bot のツール制限により、外部サービスは利用できません。")}</small>}
    </ComposerAdd>}
    {destination && !textOnly && !organizing && modeForChat &&
      <ApprovalPicker mode={modeForChat} disabled={inputDisabled} change={changeApproval} openReview={()=>setReviewOpen(true)}/>}
    {learning && destination && <small>{translate("/learn の送信先：{0}",destinationLabel(destination,models.catalog))}</small>}
    <ChatModel models={models} label={translate(target.scope==="agent" ? "Bot のモデル" : "この会話のモデル")}
      hint={target.scope==="agent" ? translate("この Bot のチャットと自動実行に反映されます。取り込みには全 Bot 共通のモデルを使います。") : undefined} current={defaultModel} custom={choice} disabled={disabled || running || waiting}
      busy={modelBusy} change={changeModel}/>
    {stop && (inputDisabled || (!prompt.trim() && !attached.length && !hasImages)) ? <button className="primary composer-send" type="button" disabled={stopping}
        onClick={()=>{setStopping(true);void stop().finally(()=>setStopping(false));}}><Square aria-hidden fill="currentColor"/><span>{translate("中止")}</span></button>
      : chooseBot ? null : !destination ? <button className="primary" disabled={disabled || !configure}><SlidersHorizontal/>{translate("AI を設定")}</button>
      : responding || waiting ? <button className="primary composer-send" type="button" disabled={blocked} data-mode={steer ? "steer" : "queue"}
          aria-description={available ? translate("⌘ を押しながら送信すると方式を切り替えます") : translate("現在の回答の後に送ります")}
          onClick={event=>void submit(event.metaKey)}>{steer ? <ArrowUp/> : <ListPlus/>}<span>{steer ? translate("追加指示") : translate("待機列に追加")}</span></button>
      : <button className="primary composer-send" disabled={blocked} aria-description={sendLabel}><ArrowUp aria-hidden/><span>{sendLabel}</span></button>}
    </div>
  </form>
  {reviewOpen && <AutoReviewDialog api={api} close={()=>setReviewOpen(false)}/>}
  </>;
}
