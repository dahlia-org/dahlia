import { projectLabel, translate } from "./language";
import { useState, type ComponentProps } from "react";
import { AudioLines, CalendarDays, Camera, FileText, Info, LayoutDashboard, NotebookPen } from "lucide-react";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../../lib/components/ui/tabs";
import type { Client, State } from "../contract/api";
import type { MeetingPage } from "../contract/library";
import { StartRecording } from "./StartRecording";
import { RecordingActions } from "./ActiveJobs";
import { Chat } from "./Chat";
import { MeetingInfo } from "./MeetingInfo";
import { ProjectMark } from "./projects/ProjectMark";
import { Notes } from "./Notes";
import { Screenshots } from "./Screenshots";
import { Summary } from "./summary/Summary";
import { Transcript } from "./Transcript";
import { VersionedEditor } from "./VersionedEditor";
import { date, phases } from "./time";
import type { WorkspaceNavigation } from "./workspace-navigation";

type Props = {
  api: Client;
  state: State;
  page: MeetingPage;
  changes: EventTarget;
  detail: WorkspaceNavigation["detail"];
  act: (request: Promise<void>) => Promise<void>;
  notify: (message: string) => void;
  reportSummarySave: (version:string,message:string) => void;
  openSummarySettings: (focus?:string) => void;
  openAISettings: () => void;
  capture?: (id: string) => void;
  open: (id: string) => void;
};

function MeetingHeader({api, state, page, detail, act, capture, open}: Pick<Props, "api" | "state" | "page" | "detail" | "act" | "capture" | "open">) {
  const {id, title, created} = page;
  const {job, metadata} = state;
  const project = state.projects.find(item => item.id === (metadata ? metadata.projectId : page.initialProject));
  const {switching, edit} = detail;
  const [input, setInput] = useState<{id:string; title:string}>();
  function rename(title: string, composing: boolean) {
    setInput({id, title});
    if (!composing) edit({...page, title}, "title");
  }
  return <header className="meeting-header">
    <div className="title">
      <input readOnly={switching} className="meeting-title" aria-label={translate("ミーティング名")} placeholder={translate("新しいミーティング")}
        aria-description={title} value={input?.id === id ? input.title : title} maxLength={120} autoFocus={!metadata && detail.tab !== "note"}
        onChange={event => rename(event.target.value, (event.nativeEvent as InputEvent).isComposing)}
        onCompositionEnd={event => rename(event.currentTarget.value, false)} onBlur={() => setInput(undefined)}
        onKeyDown={event => { if (event.key === "Enter" && !event.nativeEvent.isComposing) event.currentTarget.blur(); }}/>
      <div className="meta"><span><CalendarDays/>{date(created)}</span>
        {project && <button className="meeting-project" aria-description={projectLabel(project.name)}
          onClick={() => detail.selectTab("info")}><ProjectMark appearance={project.appearance}/>
          <bdi className="truncate">{projectLabel(project.name)}</bdi></button>}
      </div>
    </div>
    <div className="actions">
      <StartRecording meeting={id} job={job} disabled={switching || !!metadata?.trashed}
        start={()=>detail.startRecording(id)} stop={recording=>act(api.stop({recording}))} open={open}/>
      <button id="capture" className="icon" aria-label={translate("スクリーンショットを撮る")}
        aria-description={state.joinPlan.analyzeCaptures ? translate("撮影画像を AI に送信") : undefined}
        disabled={!capture} onClick={() => capture?.(id)}><Camera/>{state.joinPlan.analyzeCaptures && <span>AI</span>}</button>
      {metadata?.trashed && <button onClick={() => act(api.organize({id, trashed: false}))}>{translate("ゴミ箱から戻す")}</button>}
      {job?.meeting === id && <RecordingActions api={api} act={act} job={job}/>}
    </div>
  </header>;
}

// Every panel holds its own controls, so the panel itself stays out of the focus order.
function TabPanel(props: ComponentProps<typeof TabsContent>) {
  return <TabsContent {...props} tabIndex={undefined}/>;
}

function MeetingTabs({api, state, page, changes, detail, act, notify, reportSummarySave, capture, openSummarySettings, openAISettings}: Props) {
  const {id} = page;
  const {switching, edit, tab, selectTab, shareThread, jump} = detail;
  const {recordings, shots, job, documents, generating} = state;
  const latest = recordings.at(-1)?.id;
  const destination = jump?.latest === latest ? jump : undefined;
  const thread = shareThread ?? state.canvasThread;
  return <Tabs value={tab} onValueChange={selectTab} className="tabs">
    <TabsList aria-label={translate("会議の記録")}>
      <TabsTrigger value="summary" aria-keyshortcuts="Meta+1"><FileText/><span>{translate("要約")}</span></TabsTrigger>
      <TabsTrigger value="note" aria-keyshortcuts="Meta+2"><NotebookPen/><span>{translate("メモ")}</span></TabsTrigger>
      <TabsTrigger value="images" aria-keyshortcuts="Meta+3"><Camera/><span>{translate("画像")}</span>{shots.length > 0 && <small>{shots.length}</small>}</TabsTrigger>
      <TabsTrigger value="text" aria-keyshortcuts="Meta+4"><AudioLines/><span>{translate("文字起こし")}</span></TabsTrigger>
      <TabsTrigger value="canvas" aria-keyshortcuts="Meta+5"><LayoutDashboard/><span>Canvas</span></TabsTrigger>
      <TabsTrigger value="info" aria-keyshortcuts="Meta+6"><Info/><span>{translate("会議情報")}</span></TabsTrigger>
    </TabsList>
    <TabPanel value="summary">
      <Summary reportSummarySave={reportSummarySave} summaryDrives={state.summaryDrives} api={api} changes={changes} id={id} current={documents?.summary} draft={!state.metadata} trashed={state.metadata?.trashed}
        generating={generating} recordings={recordings} shots={shots} visitShot={detail.visitShot} openChat={next => selectTab("chat", next)}
        generation={state.generation} openSummarySettings={openSummarySettings} openAISettings={openAISettings}/>
    </TabPanel>
    <TabPanel value="canvas">
      <VersionedEditor api={api} changes={changes} id={id} current={documents?.canvas} draft={!state.metadata} trashed={state.metadata?.trashed}
        meetingTitle={page.title} creatingCanvasThread={state.creatingCanvasThread} live={!!(state.canvasRecording || state.canvasRunning)}
        generating={generating} openChat={next => selectTab("chat", next)} generation={state.generation} openAISettings={openAISettings}/>
    </TabPanel>
    {tab === "chat" && <section className="meeting-chat" aria-label={translate("会議チャット")}><Chat key={`${thread ?? id}:${detail.position ?? ""}:${detail.threadVisit}`} initialThread={thread} position={detail.position} api={api} id={id} changes={changes}
      visitThread={detail.visitThread} resolveThread={detail.resolveThread}
      configureChat={state.generation.chatConfigured ? undefined : openAISettings}/></section>}
    <TabPanel value="info"><MeetingInfo api={api} id={id} state={state} act={act} notify={notify} openChat={()=>selectTab("chat")}/></TabPanel>
    <TabPanel value="text">
      <Transcript key={`${id}:${latest}:${destination?.visit}`} initialRecording={destination?.recording} hit={destination?.hit}
        switching={switching} correctionInput={detail.correctionInput}
        api={api} id={id} recordings={recordings} job={job} canRecord={!job && !state.metadata?.trashed}
        retry={params => act(api.transcribe(params))}/>
    </TabPanel>
    <TabPanel value="note"><Notes page={page} readOnly={switching} autoFocus={!state.metadata} save={next => edit(next, "note")}/></TabPanel>
    <TabPanel value="images"><Screenshots key={id} api={api} id={id} shots={shots} jump={jump} locked={job?.meeting===id || !!state.metadata?.trashed}
      shortcut={!!capture && (job?.phase !== "recording" || job.meeting === id)}/></TabPanel>
  </Tabs>;
}

export function MeetingDetail(props: Props) {
  const {api, state, page, act} = props;
  const {id} = page;
  const {canvasRecording, canvasRunning, generationRunId} = state;
  const job = state.job?.meeting === id ? state.job : undefined;
  return <div className="panel">
    <MeetingHeader {...props}/>
    {(canvasRunning || (canvasRecording && job?.phase !== "recording")) && <div className="actions">
      {canvasRecording && job?.phase !== "recording" && <button onClick={() => act(api.liveCanvas({recording: canvasRecording, enabled: false}))}>{translate("残りの送信を停止")}</button>}
      {canvasRunning && <button onClick={() => act(api.interruptCanvas({id}))}>{translate("今回の Canvas 生成を中止")}</button>}
    </div>}
    {generationRunId && state.generating !== "summary" && <button onClick={() => act(api.interrupt({id,runId:generationRunId}))}>{translate("AI 生成を中止")}</button>}
    <MeetingTabs {...props}/>
    {job?.phase === "transcribing" && <footer role="status">{translate(phases[job.phase])}</footer>}
  </div>;
}
