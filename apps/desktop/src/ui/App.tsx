import { requestError, translate, useDisplayLanguage } from "./language";
import { useEffect, useEffectEvent, useRef, useState } from "react";
import { CalendarDays } from "lucide-react";
import type { Client } from "../contract/api";
import { ActiveJobs } from "./ActiveJobs";
import { RecordingDock } from "./RecordingDock";
import { SummaryActivity } from "./summary/SummaryActivity";
import { Schedule } from "./calendar/Schedule";
import { AgendaProvider } from "./calendar/AgendaProvider";
import { ShelfPublisher, type ThreadShelf } from "./chat/thread-shelf";
import { ChatPlacement } from "./chat/window-placement";
import { ChatDock } from "./chat/ChatDock";
import { NewChatCommands } from "./chat/NewChatCommands";
import { DockToggle } from "./dock/SideDock";
import { ReviewShortcuts } from "./chat/ReviewShortcuts";
import type { MainDestination } from "../contract/chat-window";
import { Agents } from "./agents/Agents";
import { AgentHeading } from "./agents/AgentHeading";
import { AgentDirectory } from "./agents/AgentDirectory";
import { useAgentLink } from "./agents/useAgentLink";
import { Home } from "./Home";
import { Breadcrumbs } from "./Breadcrumbs";
import { Projects } from "./projects/Projects";
import { MeetingDetail } from "./MeetingDetail";
import { TranscriptionNotice } from "./PendingRecordings";
import { Sidebar } from "./Sidebar";
import { WorkspaceButtons } from "./SidebarTabs";
import type { SearchLocation } from "./search/sidebar-scopes";
import { chatPlace } from "./navigation";
import { useWindowErrors, WindowErrors } from "./WindowErrors";
import { WindowNavigation } from "./WindowNavigation";
import { UpdateButton } from "./UpdateButton";
import { Settings, useSetupProgress } from "./settings/Settings";
import { requestSetting, useSettingRoute } from "./setting-route";
import { gatewayDestination } from "../contract/setting-navigation";
import { ServiceConnections } from "./useExternalService";
import { useWorkspaceNavigation } from "./workspace-navigation";
import "./style.css";

type Props = {api: Client; changes: EventTarget; workspace: string};

export function App({api, changes, workspace}: Props) {
  useDisplayLanguage();
  const [notice, setNotice] = useState("");
  const [shelf,publish]=useState<ThreadShelf>();
  const agentSettings=useRef<()=>void>(null);
  const searchSession = useRef<SearchLocation>({filter: {}});
  const errors = useWindowErrors();
  const [shooting, setShooting] = useState(false);
  const navigation = useWorkspaceNavigation(api, changes, workspace, errors.report);
  const {settings,showSettings,showSetup,showAgentSettings,editAgent,handled} = useSettingRoute(changes,navigation);
  useAgentLink(api,changes,navigation,!!settings,errors.report);
  const setup = useSetupProgress(workspace);
  const {state, page, place, sidebar, navigate, visit, projects, openRecording, saveError, flush} = navigation;
  const viewing = place.page === "meeting";
  const agentBar=place.page==="ai" && (!!place.agent || place.section==="inbox");
  const {dock}=navigation;
  const heading=state && place.page==="ai" && <AgentHeading key={place.agent} api={api} place={place} visit={visit} shelf={shelf}
    settings={()=>place.agent && place.section==="inbox" ? showAgentSettings(place.agent) : agentSettings.current?.()}/>;
  const meetingProject = state?.metadata ? state.metadata.projectId : page?.initialProject;
  const job = state?.job;
  const recordable = state && !job && !navigation.detail.switching;
  const startQuickRecording = recordable ? () => navigate(undefined,true) : undefined;
  const quickRecord = viewing ? undefined : startQuickRecording;
  const recordingControls = state && job && job.phase !== "transcribing" &&
    <RecordingDock key={job.recording} api={api} job={job} title={state.titles[job.meeting]} floating={!sidebar}
      visit={()=>navigate(job.meeting)} act={task=>void task.catch(error=>setNotice(requestError(error)))}/>;
  const title = page?.title.trim() || translate("新しいミーティング");
  const openSettings = () => showSettings("general");
  const workspaceButtons = <WorkspaceButtons open={openSettings} dashboard={()=>visit({page:"home"})} current={place.page==="home"}/>;
  const openSummarySettings = () => showSettings("generation","summary.model");
  const openAISettings = () => showSettings("providers");
  const checkAccess = () => showSettings("permissions");
  const showMain=useEffectEvent((event:Event)=>{
    const {location,view}=(event as CustomEvent<MainDestination>).detail;
    if (settings || document.querySelector("dialog[open]")) {
      errors.report(translate("ダイアログを閉じてから再度お試しください。"));
      return;
    }
    if (view==="settings") return openAISettings();
    if (view==="inbox") return void visit({page:"ai",section:"inbox",agent:location.id});
    void visit(chatPlace({...location,target:location}),false,undefined,"reclaim");
  });
  useEffect(()=>{
    changes.addEventListener("showMain",showMain);
    return ()=>changes.removeEventListener("showMain",showMain);
  },[changes]);

  useEffect(() => {
    if (!notice) return;
    const timer = setTimeout(() => setNotice(""), 2600);
    return () => clearTimeout(timer);
  }, [notice]);

  async function act(request: Promise<void>, meeting?: string) {
    try { await request; }
    catch (reason) { errors.report(String(reason), meeting); }
  }

  async function capture(id: string) {
    setShooting(true);
    setNotice("");
    try {
      await api.capture({id});
      errors.report("", id, "capture");
      setNotice(viewing && id === page?.id ? translate("「{0}」に保存しました", title) : translate("録音中の会議に保存しました"));
    } catch (reason) {
      errors.report(String(reason), id, "capture");
    } finally {
      setShooting(false);
    }
  }

  function content() {
    if (!state && navigation.loadError) return <div className="empty" role="alert">
      <b>{translate("会議を読み込めませんでした。")}</b><span>{navigation.loadError}</span>
      <button onClick={navigation.retryLoad}>{translate("再試行")}</button>
    </div>;
    if (!state) return <div className="empty"><CalendarDays/><b>{translate("読み込み中…")}</b></div>;
    const links = {api, state, act, projects, select: (id: string) => navigate(id)};
    switch (place.page) {
      case "schedule": return <Schedule api={api} enabled={state.calendarEnabled} place={place} change={navigation.changeSchedule} select={links.select}/>;
      case "home": return <Home {...links} openInbox={()=>visit({page:"ai",section:"inbox"})} openRecording={openRecording} openNote={id => visit({page:"meeting",id,tab:"note"})}
        openSettings={()=>showSettings("recording")} checkAccess={checkAccess}
        guide={setup.completed ? undefined : showSetup} resume={!!setup.resume}/>;
      case "projects": return <Projects key={place.id} place={place} change={navigation.changeProjectView} {...links}
        create={project => visit({page: "meeting", project})}/>;
      case "ai": return <Agents heading={!agentBar && heading} settings={agentSettings} workspace={state.workspace} api={api} changes={changes} place={place} visit={visit}
        editAgent={editAgent} handled={handled} dock={navigation.dock}
        resolveThread={navigation.resolveThread}
        configureChat={state.generation.chatConfigured ? undefined : openAISettings}/>;
      case "meeting": return page ? <MeetingDetail key={page.id} api={api} state={state} page={page} changes={changes}
        detail={navigation.detail} act={request => act(request, page.id)} notify={setNotice}
        openSummarySettings={openSummarySettings} openAISettings={openAISettings} capture={shooting ? undefined : capture} open={id=>navigate(id)}/> :
        <div className="empty"><CalendarDays/><b>{translate("ミーティングを作成")}</b>
          <button onClick={() => navigate()}>{translate("新しいミーティングを開く")}</button>
        </div>;
    }
  }

  return <AgendaProvider openMeeting={occurrence=>visit({page:"meeting",occurrence,tab:"note"})}
    openSchedule={()=>visit({page:"schedule",day:Date.now()})} api={api} changes={changes} active={!!state?.calendarEnabled && !settings}
    plan={state?.joinPlan} blocked={!!state?.job}>
    <AgentDirectory showAgentSettings={showAgentSettings} api={api} changes={changes} mode={!state ? "hidden" : place.page==="ai" ? "full" : place.page==="home" || (sidebar && navigation.sidebarTab==="chat") ? "sidebar" : "hidden"}
      created={agent=>visit({page:"ai",agent})} removed={navigation.agentRemoved}>
    <NewChatCommands changes={changes} personal={state && !navigation.detail.switching ? thread=>visit({page:"ai",thread}) : undefined}>
    <div className="shell">
    <WindowNavigation quickRecord={quickRecord} navigation={navigation} changes={changes} openSettings={openSettings} report={errors.report} capture={shooting ? undefined : capture}/>
    <Sidebar visible={sidebar} recordingControls={recordingControls} searchOpen={navigation.searchOpen} closeSearch={navigation.closeSearch}
      api={api} changes={changes} shelf={shelf} state={state} openAISettings={openSummarySettings} selected={viewing ? page?.id : undefined}
      tab={navigation.sidebarTab} switchTab={navigation.setSidebarTab} workspaceButtons={workspaceButtons}
      agentPlace={place.page==="ai" ? place : undefined} visitAgent={visit} quickRecord={startQuickRecording}
      session={searchSession} notify={setNotice} openProject={projects} selectedProject={place.page === "projects" ? place.id : undefined}
      selectedImage={place.page === "meeting" && place.tab === "images" ? place.shot : undefined}
      selectedChat={"thread" in place ? place.thread : undefined} openChat={hit=>visit(chatPlace(hit))}
      select={(id, tab, query, shot) => visit({page: "meeting", id, tab, query, shot})} create={() => navigate()}/>
    <ChatPlacement.Provider value={navigation.placement}><main>
      <div className="toolbar workspace-bar electrobun-webkit-app-region-drag">
        {agentBar && <div className="agent-bar">{!(dock?.kind==="agent" && dock.open && dock.overlay) && heading}</div>}
        {state && (viewing || place.page === "projects" || place.page === "home") &&
          <Breadcrumbs api={api} state={state} meeting={viewing ? page : undefined}
            projectId={viewing ? meetingProject : place.page === "projects" ? place.id : undefined}
            projects={projects} select={navigate}/>}
        {state && <SummaryActivity api={api} act={act} state={state} open={id=>visit({page:"meeting",id,tab:"summary"})}/>}
        <ReviewShortcuts api={api} changes={changes} visit={chat=>visit(chatPlace(chat))} report={errors.report}/>
        <UpdateButton api={api} changes={changes} report={errors.report}/>
        {!sidebar && workspaceButtons}
      </div>
      {navigation.dock && <DockToggle dock={navigation.dock}/>}
      {settings && <Settings workspace={workspace} api={api} changes={changes} initial={settings} setup={setup} audioBusy={!!state?.job} close={() => showSettings(undefined)}/>}
      {state && <TranscriptionNotice api={api} state={state} act={act} openRecording={openRecording}/>}
      {state && <ActiveJobs api={api} act={act} state={state} viewing={viewing} navigate={navigate}/>}
      <ServiceConnections.Provider value={{changes, manage:()=>requestSetting(changes,gatewayDestination)}}>
          <ShelfPublisher.Provider value={publish}>
            <div className="workspace-split" ref={navigation.split}>
              <div className="workspace-page">{content()}</div>
              {navigation.dock?.kind==="chat" && navigation.dock.open && state && <ChatDock dock={navigation.dock} api={api} changes={changes} workspace={workspace}
                configureChat={state.generation.chatConfigured ? undefined : openAISettings}
                expand={(thread,position)=>visit({page:"ai",thread,position})}/>}
            </div>
          </ShelfPublisher.Provider>
      </ServiceConnections.Provider>
      <WindowErrors local={errors} meeting={viewing ? page?.id : undefined} errors={state?.errors} checkAccess={checkAccess}
        dismiss={(id, errorId) => act(api.dismissMeetingError({id, errorId}), id)}/>
      {saveError && <div className="error-banner" role="alert"><span>{saveError}</span><button onClick={() => void flush()}>{translate("再試行")}</button></div>}
    </main></ChatPlacement.Provider>
    {notice && <div className="toast" role="status">{notice}</div>}
  </div></NewChatCommands></AgentDirectory></AgendaProvider>;
}
