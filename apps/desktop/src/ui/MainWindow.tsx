import { createEffect, createMemo, createSignal, onCleanup, Show } from "solid-js";
import { ArrowLeft, ArrowRight, House, PanelLeftClose, PanelLeftOpen, PanelRightClose, PanelRightOpen, Search, MessagesSquare, FolderOpen, Settings2, Inbox as InboxIcon } from "@lucide/solid";
import { blocksReload } from "./control-focus";
import { createMeetingEdits } from "./meeting-edits";
import { applyEdit } from "./recovery/meeting-changes";
import type { API as Contract, Client } from "../contract/api";
import { CheckAccess, RecordingDock } from "./Recording";
import { sameOccurrence, type ConferenceTarget, type Occurrence } from "../contract/calendar";
import type { PendingRecording } from "../contract/media";
import { failureMessage } from "./transcription";
import type { JoinPlan, RecordingStart } from "../contract/recording-preferences";
import { WorkspaceActions } from "./WorkspaceActions";
import { SummaryActivity } from "./summary/SummaryActivity";
import { createSetup, Settings } from "./settings/Settings";
import { MeetingReview, type Review } from "./meetings/MeetingReview";
import type { ActivitySnapshot, MeetingSnapshot, WorkspaceOverview } from "../contract/workspace";
import { language, requestError, translate as t } from "./language-core";
import { requestSetting } from "./setting-request";
import { ChatDock } from "./chat/ChatDock";
import type { ThreadList } from "./chat/ThreadPicker";
import { MainChat } from "./chat/MainChat";
import { retainedDraft } from "./chat/draft-directory";
import { watchNewChat } from "./chat/new-chat-shortcut";
import { newDraftAddress } from "../contract/chat-draft";
import { chatKey } from "../contract/chat-queue";
import type { ChatLocation, MainDestination } from "../contract/chat-window";
import { createAgentDirectory } from "./agents/agent-queries";
import { BotApproval, type ApprovalControls } from "./chat/ApprovalPicker";
import { AgentDock, type BotPage } from "./agents/AgentDock";
import { AgentViews } from "./agents/AgentViews";
import { AgentAvatar } from "./agents/AgentAvatar";
import { pendingDockEdit } from "./dock/pending-edit";
import { Inbox } from "./agents/Inbox";
import { inboxPlace, chatLocation, chatPlace, remember, resolveDraft, restorableHistory, withoutAgent, type Direction, type History, type Place, type SidebarTab } from "./navigation";
import { Schedule } from "./calendar/Schedule";
import { createAgenda } from "./calendar/Agenda";
import { AutomationList } from "./agents/AutomationList";
import { AgentDialog, type AgentEditorTarget } from "./agents/AgentDialog";
import { Breadcrumbs } from "./Breadcrumbs";
import { Home, WorkspaceOverview as WorkspacePage } from "./Home";
import { Projects } from "./projects/Projects";
import { projectPlace } from "./projects/display-mode";
import { StartupRecovery } from "./recovery/StartupRecovery";
import type { recoverPendingEdit } from "./recovery/edit-journal";
import { LibraryBrowser } from "./search/LibraryBrowser";
import { MeetingPreview } from "./MeetingPreview";
import { createLatestRequest } from "./latest-request";
import { affectsActivity, affectsMeeting, observeWorkspace } from "./workspace-changes";

type MainWindowAPI =
  Parameters<typeof WorkspaceActions>[0]["api"] &
  Parameters<typeof AgentDock>[0]["api"] &
  Parameters<typeof AgentViews>[0]["api"] &
  Parameters<typeof AutomationList>[0]["api"] &
  Parameters<typeof createAgentDirectory>[0] &
  Parameters<typeof Inbox>[0]["api"] &
  Parameters<typeof AgentDialog>[0]["api"] &
  Parameters<typeof Settings>[0]["api"] &
  Parameters<typeof SummaryActivity>[0]["api"] &
  Parameters<typeof Projects>[0]["api"] &
  Parameters<typeof Home>[0]["api"] &
  Parameters<typeof MeetingPreview>[0]["api"] &
  Parameters<typeof MainChat>[0]["api"] &
  Parameters<typeof LibraryBrowser>[0]["api"] &
  Parameters<typeof MeetingReview>[0]["api"] &
  Parameters<typeof RecordingDock>[0]["api"] &
  Pick<Client,"dismissTranscription"|"takeAgentChat"|"joinAndRecord"|"upcoming"|"record"|"stop"|"capture"|"chatWindows"|"activity"|"overview"|"meeting"|"draft"|"edit">;
type Startup=Awaited<ReturnType<typeof recoverPendingEdit>>;
type Props={watch?:boolean;api:MainWindowAPI;changes:EventTarget;open:()=>Promise<Startup>};

export function MainWindow(props:Props) {
  const [result,display]=createSignal<Startup>();
  const [error,fail]=createSignal("");
  const request=createLatestRequest();
  function open() {
    fail("");
    return request.run(props.open,display,reason=>{display(undefined);fail(String(reason));});
  }
  onCleanup(()=>request.cancel());
  createEffect(()=>true,()=>{void open();});
  return <>
    <Show when={error()}><p role="alert">{t("会議を読み込めませんでした。")}{error()}
      <button onClick={open}>{t("再試行")}</button></p></Show>
    <Show when={result()} keyed>{state=>state.recovery ?
      <StartupRecovery workspace={state.workspace} {...state.recovery} reopen={open}/> :
      <Workspace watch={props.watch} api={props.api} changes={props.changes} workspace={state.workspace}/>}</Show>
  </>;
}

function createSidebarVisibility() {
  const compact=window.matchMedia("(max-width: 650px)");
  const [visible,setVisible]=createSignal(!compact.matches);
  let visibleWhenWide=true;
  function resizeSidebar() {
    if (compact.matches) visibleWhenWide=visible();
    setVisible(!compact.matches && visibleWhenWide);
  }
  compact.addEventListener("change",resizeSidebar);
  onCleanup(()=>compact.removeEventListener("change",resizeSidebar));
  return {
    visible,
    toggle:()=>setVisible(!visible()),
    closeIfCompact:()=>{if (compact.matches) setVisible(false);},
  };
}

function Workspace(props:Omit<Props,"open"> & {workspace:string}) {
  const {api,changes}=props;
  const setup=createSetup(props.workspace);
  const [overview,setOverview]=createSignal<WorkspaceOverview>();
  const [overviewError,setOverviewError]=createSignal("");
  const [threads,publish]=createSignal<ThreadList>();
  const [panel,showPanel]=createSignal(false);
  const sidebar=createSidebarVisibility();
  const [sidebarTab,selectTab]=createSignal<SidebarTab>("meetings");
  const [searchOpen,showSearch]=createSignal(false);
  let current:Place={page:"home"};
  const [place,setPlace]=createSignal<Place>(current);
  const directory=createAgentDirectory(api,changes);
  const inbox=createMemo(()=>{const value=place();return value.page==="ai" && value.section==="inbox" ? value : undefined;});
  const botId=createMemo(()=>{const value=place();return value.page==="ai" && value.section!=="inbox" ? value.agent : undefined;});
  const files=createMemo(()=>{const value=place();return value.page==="ai" && (value.section==="views" || value.section==="view") ? value : undefined;});
  directory.roster.watch(()=>!!botId());
  const bot=createMemo(()=>directory.roster.data()?.find(item=>item.id===botId()));
  const approval=createSignal<ApprovalControls>();
  const [botPage,selectPage]=createSignal<BotPage>();
  const [overlay,obscure]=createSignal(false);
  const panelOpen=()=>botId() ? !!botPage() : panel();
  const showInbox=(agent?:string)=>visit(inboxPlace(inbox(),agent));
  let stack:History={back:[],forward:[]};
  const [history,setHistory]=createSignal<History>(stack);
  const [detail,setDetail]=createSignal<MeetingSnapshot>();
  const [sidebarAgenda,watchAgenda]=createSignal(false);
  const agenda=createAgenda(api,changes,createMemo(()=>!!overview()?.calendarEnabled &&
    (sidebarAgenda() || place().page==="home" || place().page==="schedule" || !!(detail()?.draftEvent || detail()?.metadata?.event))));
  const [meetingError,setMeetingError]=createSignal("");
  const [review,confirm]=createSignal<Review>();
  const [activity,setActivity]=createSignal<ActivitySnapshot>();
  const job=createMemo(()=>activity()?.job);
  const transcriptionNotice=createMemo(()=>activity()?.transcriptionNotice);
  const openRecording=({id,recording}:PendingRecording)=>visit({page:"meeting",id,recording,tab:"text"});
  const recordingTitle=()=>job() && activity()?.titles[job()!.meeting];
  const [busy,lock]=createSignal(false);
  const [recordError,warn]=createSignal<{message:string;checkAccess:boolean}>();
  let changing=false,capturing=false;
  const [shooting,setShooting]=createSignal(false);
  const [captureError,failCapture]=createSignal("");
  const [activityError,setActivityError]=createSignal("");
  const [notice,notify]=createSignal("");
  createEffect(notice,message=>{
    if (!message) return;
    const timer=setTimeout(()=>notify(""),2600);
    return ()=>clearTimeout(timer);
  });
  const overviewRequest=createLatestRequest(),meetingRequest=createLatestRequest(),activityRequest=createLatestRequest();
  function refreshActivity() {
    return activityRequest.run(()=>api.activity({}),result=>{
      setActivityError("");setActivity(result);
    },reason=>setActivityError(requestError(reason)));
  }
  const selected=createMemo(()=>{const current=place();return current.page==="meeting" ? current : undefined;});
  const schedule=createMemo(()=>{const current=place();return current.page==="schedule" ? current : undefined;});
  const project=createMemo(()=>{const current=place();return current.page==="projects" ? current : undefined;});
  const chat=createMemo(()=>chatLocation(place()));
  function refreshOverview() {
    setOverviewError("");
    void overviewRequest.run(()=>api.overview({}),setOverview,reason=>setOverviewError(requestError(reason)));
  }
  let readingMeeting=false;
  const edits=createMeetingEdits(api,props.workspace,page=>{
    const previous=detail();
    if (current.page!=="meeting" || previous?.meeting?.id!==page.id) return;
    const title=page.title.trim() || (current.id ? t("新しいミーティング") : "");
    setDetail({...previous,meeting:applyEdit(previous.meeting,{...page,title})});
    if (page.only!=="note" && title!==previous.meeting.title) {
      setActivity(value=>value && Object.hasOwn(value.titles,page.id)
        ? {...value,titles:{...value.titles,[page.id]:title}} : value);
      changes.dispatchEvent(new CustomEvent("meetingTitleSaved",{detail:{id:page.id,title}}));
    }
    if (!current.id && (page.title.trim() || page.note.trim())) {
      replacePlace({...current,id:page.id});
      readMeeting();
    } else if (readingMeeting) readMeeting();
  });
  function readMeeting(start:RecordingStart=false) {
    if (current.page!=="meeting" || chatLocation(current)) return;
    const {id,project,occurrence}=current;
    setMeetingError("");
    readingMeeting=true;
    void meetingRequest.run(()=>id ? api.meeting({id}) : api.draft({project,occurrence}),value=>{
      if (value.workspace!==props.workspace || !value.meeting?.id || id && value.meeting.id!==id) throw Error(t("会議を読み込めませんでした。"));
      if (occurrence && !id && value.metadata && current.page==="meeting") {
        replacePlace({...current,id:value.meeting.id});
      }
      readingMeeting=false;setDetail(value);
      if (start) {
        const ticket=revision,target=value.meeting.id;
        queueMicrotask(()=>{if (ticket===revision) void startRecording(target,start);});
      }
    },reason=>{readingMeeting=false;setMeetingError(requestError(reason));});
  }
  let revision=0;
  function replacePlace(next:Place) {
    current=next;
    setPlace(next);
  }
  function changePage(next:Place) {
    revision++;
    replacePlace(next);
  }
  function blocked() {
    if (document.body.inert || document.querySelector("[data-composing]") || pendingDockEdit()) return true;
    if (document.querySelector("dialog[open]")) {notify(t("ダイアログを閉じてから再度お試しください。"));return true;}
    if (document.querySelector("[data-chat-busy]")) {notify(t("チャットの処理または編集を終えてから移動してください。"));return true;}
    return false;
  }
  function visit(next:Place,start:RecordingStart=false) {
    if (blocked()) return;
    if (!edits.pending()) return commitNavigation(next,undefined,start);
    const ticket=++revision;
    void edits.flush().then(ok=>{
      if (ok && ticket===revision && !edits.pending() && !blocked()) commitNavigation(next,undefined,start);
    });
  }
  function commitNavigation(next:Place,direction?:Direction,start:RecordingStart=false) {
    revision++;
    if (next.page!=="ai" || next.agent!==botId() || next.section==="inbox" ||
        overlay() && !document.querySelector(".agent-dock [data-unsaved]")) selectPage(undefined);
    if (!direction && next.page==="ai" && current.page!=="ai") selectTab("chat");
    sidebar.closeIfCompact();
    stack=remember(stack,current,next,direction);
    setHistory(stack);
    replacePlace(next);
    meetingRequest.cancel();readingMeeting=false;setDetail(undefined);setMeetingError("");
    readMeeting(start);
  }
  const destination=(location:ChatLocation)=>chatPlace({...location,target:location});
  function startChat(id?:string,thread=newDraftAddress()) {
    visit(destination({id:id ?? "",scope:id ? undefined : "personal",thread}));
  }
  const [automations,showAutomations]=createSignal(false);
  const [editor,editAgent]=createSignal<AgentEditorTarget>();
  function removedAgent(id:string) {
    editAgent(undefined);
    if (current.page==="ai" && current.agent===id) {
      stack=withoutAgent(stack,id);
      commitNavigation({page:"home"},stack.back.at(-1)?.page==="home" ? "back":undefined);
    }
    stack=withoutAgent(stack,id);
    setHistory(stack);
  }
  async function openAgent(id:string) {
    if (blocked()) return;
    const ticket=++revision;
    try {
      const {agentThread}=await api.refreshChat({scope:"agent",id,thread:"",changed:[],includePage:false});
      if (ticket!==revision) return;
      const thread=agentThread ?? "";
      const active=chat();
      if (active?.scope==="agent" && active.id===id && active.thread===thread && active.position===undefined) return;
      visit({page:"ai",agent:id,thread});
    } catch (reason) {if (ticket===revision) notify(requestError(reason));}
  }
  async function travel(direction:Direction) {
    if (blocked()) return;
    const ticket=++revision;
    try {
      if (edits.pending() && !await edits.flush()) return;
      const retained=retainedDraft(api,props.workspace,()=>false);
      let windows:ChatLocation[]|undefined;
      const history=await restorableHistory(stack,direction,current,async location=>{
        if (await retained(location)) return true;
        windows ??=await api.chatWindows({});
        return windows.some(row=>chatKey(row)===chatKey(location));
      });
      if (ticket!==revision || edits.pending() || blocked()) return;
      const next=history[direction].at(-1);
      const location=next && chatLocation(next);
      if (location) await api.reclaimChat(location);
      if (ticket!==revision || edits.pending() || blocked()) return;
      stack=history;
      if (next) commitNavigation(next,direction);
      else setHistory(stack);
    } catch (reason) {if (ticket===revision) notify(requestError(reason));}
  }
  createEffect(()=>!!overview(),ready=>{
    if (!ready) return;
    async function receive() {
      const ticket=revision;
      try {
        const id=await api.takeAgentChat({});
        if (id && revision===ticket) await openAgent(id);
      } catch (reason) {if (ticket===revision) notify(requestError(reason));}
    }
    changes.addEventListener("agentChatPending",receive);
    void receive();
    return ()=>changes.removeEventListener("agentChatPending",receive);
  });
  async function showMain(event:Event) {
    const {location,view}=(event as CustomEvent<MainDestination>).detail;
    if (blocked()) return;
    if (view==="settings") {await requestSetting(changes,{page:"providers"});return;}
    if (view==="inbox") return showInbox(location.scope==="agent" ? location.id : undefined);
    const ticket=++revision;
    try {
      if (edits.pending() && !await edits.flush()) return;
      if (ticket!==revision || edits.pending() || blocked()) return;
      await api.reclaimChat(location);
      if (ticket===revision) visit(destination(location));
    } catch (reason) {if (ticket===revision) notify(requestError(reason));}
  }
  function togglePanel() {
    if (bot()) {
      if (pendingDockEdit() || document.querySelector("dialog[open],[data-composing]")) return;
      if (botPage()) {
        selectPage(undefined);
        queueMicrotask(()=>document.querySelector<HTMLButtonElement>(".dock-toggle")?.focus());
      } else selectPage("events");
    } else if (!chat() && !blocked()) showPanel(!panel());
  }
  createEffect(()=>!chat() && (!!botId() || !panel()),active=>{
    if (active) return watchNewChat(changes,()=>startChat());
  });
  const openEvent=(occurrence:Occurrence)=>visit({page:"meeting",occurrence,tab:"note"});
  const openSchedule=()=>visit({page:"schedule",day:Date.now()});
  function joinScheduled(target:ConferenceTarget,plan:JoinPlan) {
    if (job() || blocked() || current.page!=="schedule") return;
    const ticket=revision;
    void changeRecording(async()=>{
      const joined=await api.joinAndRecord({...target,plan});
      agenda.reload();
      if (ticket===revision) openMeeting(joined);
    });
  }
  const home=()=>visit({page:"home"});
  const openProject=(id?:string)=>visit(projectPlace(props.workspace,id));
  const createMeeting=(project?:string)=>visit({page:"meeting",project});
  const openMeeting=(id:string,shot?:string,tab?:string,query?:string)=>visit({page:"meeting",id,shot,tab:shot ? "images" : tab,query});
  function savedMeeting(id:string) {
    if (current.page!=="meeting" || detail()?.meeting?.id!==id) return;
    if (!current.id) replacePlace({...current,id});
    readMeeting();
  }
  async function meetingShortcut(action:"record"|"capture") {
    const location=chat();
    if (!location || location.scope) return;
    const ticket=revision;
    try {
      // Meeting chat has no preview. Recheck workspace and trash status before capture.
      const entry=await api.mainChat(location);
      if (ticket!==revision || entry.workspace!==props.workspace || entry.location.id!==location.id) return;
      if (action==="record") void startRecording(location.id);
      else if (job()?.phase!=="recording") void capture(location.id,entry.meeting);
    } catch (reason) {if (ticket===revision) notify(requestError(reason));}
  }
  async function capture(id:string,meetingTitle?:string) {
    if (capturing || document.querySelector("dialog[open]")) return;
    const title=detail()?.meeting?.id===id ? detail()?.meeting?.title : meetingTitle ?? recordingTitle();
    capturing=true;setShooting(true);failCapture("");
    try {
      await api.capture({id});
      if (current.page==="meeting" && !current.id) savedMeeting(id);
      notify(t("「{0}」に保存しました",title || t("新しいミーティング")));
    } catch (reason) {failCapture(requestError(reason));}
    finally {capturing=false;setShooting(false);}
  }
  async function changeRecording(action:()=>Promise<void>,checkAccess=false) {
    if (changing) return;
    changing=true;lock(true);warn(undefined);
    try {await action();}
    catch (reason) {warn({message:requestError(reason),checkAccess});}
    finally {
      await refreshActivity();
      changing=false;lock(false);
    }
  }
  function startRecording(id:string,start:RecordingStart=true,conference?:ConferenceTarget & {plan:JoinPlan}) {
    if (job() || blocked() || detail()?.metadata?.trashed) return;
    const ticket=revision;
    return changeRecording(async()=>{
      if (edits.pending() && !await edits.flush()) return;
      const target=current.page==="meeting" && chatLocation(current) ? current.id : detail()?.meeting?.id;
      if (ticket!==revision || blocked() || job() || target!==id) return;
      if (conference) {
        const linked=detail()?.metadata?.event ?? detail()?.draftEvent;
        if (!linked || !sameOccurrence(linked,conference) || detail()?.metadata?.trashed) return;
        const joined=await api.joinAndRecord({...conference,id:detail()?.metadata ? id : undefined});
        agenda.reload();
        if (joined!==id) {
          if (ticket===revision && !edits.pending()) openMeeting(joined);
          return;
        }
      } else await api.record({id,expected:typeof start==="boolean" ? undefined : start});
      savedMeeting(id);
    },true);
  }
  function stop() {
    const active=job();
    if (active?.phase==="recording") void changeRecording(()=>api.stop({recording:active.recording}));
  }
  function quick() {
    if (!changing && !job()) visit({page:"meeting"},true);
  }
  const controls={get job(){return job();},get busy(){return busy();},stop,open:openMeeting};
  const dock=()=><Show when={job()?.recording} keyed>{_key=> <RecordingDock api={api} {...controls} job={job()!}
    title={recordingTitle()} floating={!sidebar.visible()}/>}</Show>;
  function search() {
    showSearch(true);
  }
  function handleShortcut(event:KeyboardEvent) {
    if (event.defaultPrevented || event.repeat || event.isComposing || event.keyCode===229 || document.querySelector("dialog[open]")) return;
    const key=event.key.toLowerCase();
    if (key==="escape" && botPage() && overlay()) {
      const active=document.activeElement;
      if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey ||
        !active?.closest(".agent-dock,.dock-toggle") || active.closest("input,textarea,select,[contenteditable]") ||
        document.querySelector(":popover-open")) return;
      togglePanel();
    }
    else if (event.ctrlKey && key==="0") home();
    else if (event.ctrlKey && key==="1") {
      if (current.page==="meeting" && current.id) openMeeting(current.id);
      else if (current.page!=="meeting") createMeeting();
    }
    else if (event.ctrlKey && key==="2") openProject();
    else if (event.ctrlKey && key==="3") startChat();
    else if (!event.metaKey) return;
    else if (key==="[") travel("back");
    else if (key==="]") travel("forward");
    else if (key==="," && !event.shiftKey && !event.altKey && !event.ctrlKey) void requestSetting(changes,{page:"general"});
    else if (/^[1-6]$/.test(key) && !event.shiftKey && !event.ctrlKey && !event.altKey) {
      const tab=document.querySelector<HTMLButtonElement>(`.meeting-preview [aria-keyshortcuts="Meta+${key}"]`);
      if (!tab) return;
      tab.focus();tab.click();
    }
    else if (key==="n" && !event.shiftKey && !event.altKey && !event.ctrlKey) createMeeting();
    else if (key==="r" && event.shiftKey && !event.altKey && !event.ctrlKey) {
      if (job()) stop();
      else if (current.page==="meeting" && chat()) void meetingShortcut("record");
      else if (current.page==="meeting") document.getElementById("action")?.click();
      else quick();
    }
    else if (key==="s" && event.shiftKey && !event.altKey && !event.ctrlKey) {
      const active=job();
      if (active?.phase==="recording") void capture(active.meeting);
      else if (current.page==="meeting" && chat()) void meetingShortcut("capture");
      else document.getElementById("capture")?.click();
    }
    else if (key==="f") search();
    else if (key==="b" && event.shiftKey && !event.altKey && !event.ctrlKey && (!chat() || bot())) togglePanel();
    else if (key==="b" && !event.shiftKey) sidebar.toggle();
    else return;
    event.preventDefault();
  }
  const reloadKey="dev-place:"+props.workspace;
  function guardReload(event:Event) {
    if (!overview() || job() || changing || capturing || edits.pending() || blocksReload()) {
      event.preventDefault();return;
    }
    if (props.watch) {
      try {window.sessionStorage.setItem(reloadKey,JSON.stringify(current));}
      catch {event.preventDefault();}
    }
  }
  function handleOpenMeeting(event:Event) {
    const {id,start}=(event as CustomEvent<Contract["webview"]["messages"]["openMeeting"]>).detail;
    if (start) {if (!changing && !job()) visit({page:"meeting",id},start);return;}
    if (id) openMeeting(id);
    else createMeeting();
  }
  changes.addEventListener("openMeeting",handleOpenMeeting);
  changes.addEventListener("showMain",showMain);
  changes.addEventListener("canReload",guardReload);
  window.addEventListener("keydown",handleShortcut);
  onCleanup(observeWorkspace(changes,change=>{
    if (change.kind==="conversation" && change.resolvedDraft!==undefined && change.thread) {
      stack=resolveDraft(stack,{...change.target,thread:change.resolvedDraft},change.thread);
      setHistory(stack);
    }
    if (affectsActivity(change,activity())) refreshActivity();
    if (change.kind==="projects" || change.kind==="preferences") refreshOverview();
    if (current.page==="meeting" && current.id && affectsMeeting(change,current.id)) readMeeting();
    else if (current.page==="meeting" && !current.id && detail()?.draftEvent && change.kind==="meeting" && detail()?.meeting?.id===change.id)
      savedMeeting(change.id);
  }));
  onCleanup(()=>{
    revision++;overviewRequest.cancel();meetingRequest.cancel();activityRequest.cancel();
    changes.removeEventListener("showMain",showMain);
    changes.removeEventListener("openMeeting",handleOpenMeeting);
    changes.removeEventListener("canReload",guardReload);
    window.removeEventListener("keydown",handleShortcut);
  });
  createEffect(()=>true,()=>{
    refreshOverview();refreshActivity();
    if (!props.watch) return;
    let saved:Place;
    try {
      const value=window.sessionStorage.getItem(reloadKey);
      if (!value) return;
      window.sessionStorage.removeItem(reloadKey);
      saved=JSON.parse(value);
    } catch {return;}
    if (saved && ["meeting","ai","projects","workspace","schedule"].includes(saved.page)) commitNavigation(saved);
  });
  return <div class="shell" data-renderer="solid">
    <div class="window-navigation" role="group" aria-label={t("ナビゲーション")}>
      <button aria-expanded={sidebar.visible() ? "true" : "false"} aria-description={t("サイドバーの表示切り替え (⌘B)")} aria-keyshortcuts="Meta+B"
        aria-label={t(sidebar.visible() ? "サイドバーを閉じる" : "サイドバーを開く")} onClick={sidebar.toggle}>
        {sidebar.visible() ? <PanelLeftClose/> : <PanelLeftOpen/>}
      </button>
      <button aria-label={t("戻る")} aria-description={t("戻る (⌘[)")} aria-keyshortcuts="Meta+[" disabled={!history().back.length} onClick={()=>travel("back")}><ArrowLeft/></button>
      <button aria-label={t("進む")} aria-description={t("進む (⌘])")} aria-keyshortcuts="Meta+]" disabled={!history().forward.length} onClick={()=>travel("forward")}><ArrowRight/></button>
      <button aria-label={t("検索")} aria-description={t("全文検索 (⌘F)")} aria-keyshortcuts="Meta+F" onClick={search}><Search/></button>
      <button aria-label={t("個人チャット")} onClick={()=>startChat()}><MessagesSquare/></button>
      <button aria-label={t("ダッシュボード")} onClick={home}><House/></button>
      <Settings setup={setup} audioBusy={!!job()} api={api} changes={changes} workspace={props.workspace}/>
    </div>
    <Show when={editor()} keyed>{target=>
      <AgentDialog target={target} api={api} changes={changes} close={()=>editAgent(undefined)} removed={removedAgent}
        created={id=>{editAgent(undefined);queueMicrotask(()=>void openAgent(id));}}/>}
    </Show>
    <Show when={automations()}>
      <AutomationList roster={directory.roster} api={api} changes={changes} calendarEnabled={overview()?.calendarEnabled} visit={visit}
        settings={id=>editAgent({id,action:"settings"})} close={()=>showAutomations(false)}/>
    </Show>
    <LibraryBrowser sidebarTab={sidebarTab()} selectTab={selectTab} searchOpen={searchOpen()} closeSearch={()=>showSearch(false)} threads={threads()} workspace={props.workspace} openThread={location=>visit(destination(location))}
      showAutomations={()=>showAutomations(true)} editAgent={target=>{if (!pendingDockEdit()) editAgent(target);}} directory={directory} inbox={!!inbox()} showInbox={()=>showInbox()}
      openAgent={id=>inbox() ? showInbox(id) : openAgent(id)} agent={inbox()?.agent ?? botId()}
      agenda={agenda} watchAgenda={watchAgenda} calendar={overview()?.calendarEnabled} source={overview()?.calendarSource}
      schedule={openSchedule} event={openEvent} dock={dock} quick={quick} busy={busy()} create={createMeeting} api={api} changes={changes} review={confirm} job={job()} visible={sidebar.visible()} projects={overview()?.projects ?? []}
      openProject={openProject} selectedProject={project()?.id}
      active={chat()} openChat={hit=>visit(chatPlace(hit))}
      series={detail()?.metadata?.event?.series} selected={selected()?.id} shot={selected()?.shot} open={openMeeting}/>
    <Show when={!sidebar.visible()}>{dock()}</Show>
    <main>
      <div class="toolbar workspace-bar electrobun-webkit-app-region-drag">
        <Show when={selected() || project() || place().page==="home" || place().page==="workspace"}>
          <Breadcrumbs api={api} changes={changes} items={overview()?.projects ?? []}
            projectId={selected() ? detail()?.metadata ? detail()?.metadata?.projectId : detail()?.meeting?.initialProject : project()?.id}
            meeting={selected() ? detail()?.meeting : undefined} workspace={()=>visit({page:"workspace"})} projects={openProject} open={openMeeting}/>
        </Show>
        <Show when={bot()}>{agent=><div class="agent-bar">
          <nav class="agent-heading electrobun-webkit-app-region-no-drag" aria-label={t("パンくず")} inert={overlay()}>
            <div class="agent-switcher"><button class="agent-crumb" aria-description={t("チャット")} onClick={()=>void openAgent(agent().id)}>
              <AgentAvatar agent={agent()}/><bdi class="truncate">{agent().name}</bdi>
            </button></div>
            <button class="agent-section" aria-label={t("ファイル")} onClick={()=>visit({page:"ai",section:"views",agent:agent().id})}>
              <FolderOpen/><span>{t("ファイル")}</span>
            </button>
            <button class="agent-section" aria-label={t("受信箱")} onClick={()=>showInbox(agent().id)}><InboxIcon/><span>{t("受信箱")}</span></button>
            <button class="agent-settings" aria-label={t("Bot の設定")} onClick={()=>{if (!pendingDockEdit()) selectPage("settings");}}><Settings2/></button>
          </nav>
        </div>}</Show>
        <WorkspaceActions api={api} changes={changes} visit={hit=>visit(chatPlace(hit))} report={notify}/>
        <Show when={activity()}>{snapshot=><SummaryActivity api={api} state={snapshot()} open={id=>openMeeting(id,undefined,"summary")}/>}</Show>
      </div>
      <Show when={bot() || !chat() && !botId()}>
        <button class="dock-toggle electrobun-webkit-app-region-no-drag" onClick={togglePanel} aria-keyshortcuts="Meta+Shift+B"
          aria-expanded={panelOpen() ? "true" : "false"} aria-controls={panelOpen() ? botId() ? "agent-dock" : "chat-dock" : undefined}
          aria-label={t(botId() ? botPage() ? "Bot パネルを閉じる" : "Bot パネルを開く" : panel() ? "チャットパネルを閉じる" : "チャットパネルを開く")}>
          {panelOpen() ? <PanelRightClose/> : <PanelRightOpen/>}
        </button>
      </Show>
      <Show when={overviewError() || activityError()}><p role="alert">{overviewError() || activityError()} <button onClick={()=>{refreshOverview();refreshActivity();}}>{t("再試行")}</button></p></Show>
      <Show when={captureError()}><p role="alert">{captureError()} <CheckAccess changes={changes}/><button onClick={()=>failCapture("")}>{t("閉じる")}</button></p></Show>
      <Show when={recordError()}>{error=><p role="alert">{error().message}
        {error().checkAccess && <CheckAccess changes={changes}/>}<button onClick={()=>warn(undefined)}>{t("閉じる")}</button>
      </p>}</Show>
      <Show when={transcriptionNotice()?.failure}>{failure=><div class="active-job" role="status">
        <button class="return" onClick={()=>openRecording(transcriptionNotice()!)}>
          <span class="truncate">{transcriptionNotice()?.title}</span>{(language(),failureMessage(failure()))}
        </button>
        <button onClick={()=>void api.dismissTranscription({attempt:failure().attempt}).catch(reason=>notify(requestError(reason)))}>{t("通知を閉じる")}</button>
      </div>}</Show>
      <BotApproval value={approval}><div class="workspace-split">
        <div class="workspace-page" inert={overlay()}>
          <Show when={files()} keyed>{page=>
            <div class="panel agents">
              <Show when={bot()} fallback={<p class="empty">{directory.roster.error() || t(directory.roster.data() ? "Bot が見つかりません。" : "読み込み中…")}</p>}>
                {agent=><AgentViews id={page.agent} name={agent().name} api={api} changes={changes} visit={visit} path={page.section==="view" ? page.path : undefined}/>}
              </Show>
            </div>}
          </Show>
          <Show when={chat()} keyed>{location=>
            <MainChat publish={publish} api={api} changes={changes} workspace={props.workspace} location={location}
              select={next=>{
                // A send can resolve its own draft while busy. Leaving the chat must still guard unsaved edits.
                if (next.scope===location.scope && next.id===location.id) commitNavigation(destination(next));
                else visit(destination(next));
              }}/>}
          </Show>
          <Show when={!chat()}>
            <Show when={inbox()} keyed>{page=>
              <Inbox api={api} changes={changes} place={page} roster={directory.roster} visit={visit} openAgent={openAgent}
                settings={id=>editAgent({id,action:"settings"})}/>}
            </Show>
            <Show when={place().page==="workspace"}>
              <WorkspacePage api={api} changes={changes} items={overview()?.projects ?? []} open={openMeeting} projects={openProject}/>
            </Show>
            <Show when={place().page==="home"}>
              <Home openRecording={openRecording} busy={busy() || !!job() || !activity()}
                transcribe={({id,recording,failure})=>{if (!job()) void changeRecording(()=>api.transcribe({id,recording,retryAttempt:failure?.attempt}));}}
                openInbox={()=>showInbox()} counts={directory.counts} guide={setup.marker()==="done" ? undefined : setup.open} resume={!!setup.resume()} agenda={agenda} source={overview()?.calendarEnabled ? overview()?.calendarSource : undefined}
                event={openEvent} schedule={openSchedule} create={()=>visit({page:"meeting",tab:"note"})} api={api} changes={changes} workspace={props.workspace} open={openMeeting} projects={openProject}/>
            </Show>
            <Show when={schedule()}>{page=>
              <Schedule api={api} agenda={agenda} enabled={!!overview()?.calendarEnabled} place={page()} open={openEvent}
                plan={overview()?.joinPlan} join={joinScheduled} busy={busy()} blocked={!!job()}
                change={changePage}/>}
            </Show>
            <Show when={project()}>{page=>
              <Show when={overview()} fallback={!overviewError() && <p role="status">{t("読み込み中…")}</p>}>{data=>
                <Projects create={createMeeting} api={api} changes={changes} place={page()} items={data().projects} open={openMeeting} projects={openProject}
                  workspace={props.workspace} change={changePage}/>}
              </Show>}
            </Show>
            <Show when={selected()}>
              <Show when={meetingError()}><p role="alert">{meetingError()} <button onClick={()=>readMeeting()}>{t("再試行")}</button></p></Show>
              <Show when={detail()?.meeting?.id} keyed fallback={!meetingError() && <p role="status">{t("読み込み中…")}</p>}>{id=>
                <MeetingPreview projects={overview()?.projects ?? []} saved={savedMeeting} source={overview()?.calendarEnabled ? overview()?.calendarSource : undefined}
                  agenda={agenda} plan={overview()?.calendarEnabled ? overview()?.joinPlan : undefined}
                  join={(target,plan)=>void startRecording(id,true,{...target,plan})} generation={overview()?.generation} changes={changes} notify={notify} shooting={shooting()} capture={()=>void capture(id)} analyze={!!overview()?.joinPlan.analyzeCaptures}
                  controls={controls} start={()=>startRecording(id)} api={api} detail={detail()!} meeting={edits.visible(detail()!.meeting!)} draft={!selected()?.id} edits={edits} recording={selected()?.recording} tab={selected()?.tab} query={selected()?.query} shot={selected()?.shot}
                  chat={thread=>startChat(id,thread)} restore={()=>confirm({mode:"restore",ids:[id]})} visitShot={shot=>openMeeting(id,shot)}
                  select={tab=>{
                    if (current.page!=="meeting" || current.tab===tab) return;
                    replacePlace({...current,tab,shot:undefined,query:undefined,recording:undefined});
                  }}/>
              }</Show>
            </Show>
          </Show>
        </div>
        {overlay() && <button class="agent-panel-backdrop" tabindex={-1} onClick={togglePanel} aria-label={t("Bot パネルを閉じる")}/>}
        <Show when={botPage() && bot()?.id} keyed>{id=>
          <AgentDock id={id} api={api} changes={changes} agent={bot()!} roster={directory.roster.data() ?? []} page={botPage()!}
            visit={visit} openAgent={openAgent} edit={action=>{if (!pendingDockEdit()) editAgent({id,action});}}
            select={selectPage} overlay={obscure}/>}
        </Show>
        <Show when={!botId() && !chat() && panel()}>
          <ChatDock api={api} workspace={props.workspace} changes={changes} publish={publish} expand={location=>visit(destination(location))}/>
        </Show>
      </div></BotApproval>
    </main>
    <Show when={review()} keyed>{value=><MeetingReview api={api} changes={changes} generation={overview()?.generation} batch={!!activity()?.batch} projects={overview()?.projects ?? []} recording={job()?.meeting}
      review={value} close={()=>confirm(undefined)} done={message=>{confirm(undefined);value.done?.();notify(message);}}/>}</Show>
    <Show when={notice()}><div class="toast" role="status">{notice()}</div></Show>
  </div>;
}
