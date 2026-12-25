import { useEffect, useRef, useState } from "react";
import type { Client } from "../contract/api";
import { observeWorkspace } from "./workspace-changes";
import { useWorkspaceData } from "./workspace-data";
import type { LineHit, PendingRecording } from "../contract/media";
import type { RecordingStart, RecordingSetup } from "../contract/recording-preferences";
import { useMeetingEdits } from "./meeting-edits";
import { requestError, translate } from "./language";
import { chatLocation, remember, resolveDraft, restorableHistory, withoutAgent, type Direction, type History, type Place, type ProjectPlace, type SchedulePlace, type SidebarTab } from "./navigation";
import { retainedDraft } from "./chat/draft-directory";
import { projectPlace } from "./projects/display-mode";
import { useWindowPlacement } from "./chat/window-placement";
import { dockKind } from "./dock/layout";
import { useWorkspaceDock } from "./dock/useWorkspaceDock";
import { pendingDockEdit } from "./dock/pending-edit";

type NavigationClient = Pick<Client, "overview" | "activity" | "meeting" | "draft" | "edit" | "locateLine" | "record" | "chatWindows" | "openChatWindow" | "reclaimChat" | "chatDraftMarkers" | "currentAgentThread">;
type Jump = {visit: number; latest?: string; recording?: string; hit: LineHit | null; shot?: string};

type ReportError = (message: string, meeting?: string, source?: "start") => void;

export function useWorkspaceNavigation(api: NavigationClient, changes: EventTarget, workspace: string, report: ReportError) {
  const [sidebar, setSidebar] = useState(() => window.innerWidth > 650);
  const [sidebarTab, setSidebarTab] = useState<SidebarTab>("meetings");
  const [searchOpen,setSearchOpen]=useState(false);
  const [place, setPlace] = useState<Place>({page: "home"});
  const placement=useWindowPlacement(api,changes,report);
  const [history, setHistory] = useState<History>({back: [], forward: []});
  const [tab, setTab] = useState("text");
  const [shareThread, setShareThread] = useState<string>();
  const [threadVisit, changeThread] = useState(0);
  const [jump, setJump] = useState<Jump>();
  const {state, selection, open, close, saved, loadError, retryLoad} = useWorkspaceData(api, changes, workspace, report);
  const {dock,split,showTasks}=useWorkspaceDock(state ? dockKind(place,tab) : undefined);
  const [switching, setSwitching] = useState(false);
  const revision = useRef(0);
  const navigating = useRef(false);
  const correctionInput = useRef<HTMLTextAreaElement>(null);

  function pendingCorrection() {
    correctionInput.current?.focus();
    return !!correctionInput.current;
  }
  const draft = state?.meeting && !state.metadata;
  const {display, edit, flush, saveError, pending} = useMeetingEdits(api, workspace, saved);

  useEffect(()=>observeWorkspace(changes,change=>{
    if (change.kind!=="conversation" || change.resolvedDraft===undefined || !change.thread) return;
    const {target,resolvedDraft,thread}=change;
    setHistory(current=>resolveDraft(current,{...target,thread:resolvedDraft},thread));
  }),[changes]);

  useEffect(() => {
    function guard(event: Event) {
      const editing = document.activeElement?.matches("input:not([type=search]), textarea, [contenteditable=true]");
      if (editing || pending.current || saveError || navigating.current || document.querySelector("dialog[open], [data-unsaved]")) {
        event.preventDefault();
        return;
      }
      if (import.meta.env.MODE === "watch") {
        sessionStorage.setItem("dev-place", JSON.stringify(place.page === "meeting" ? {page: "meeting", id: draft ? undefined : place.id, project: draft ? place.project : undefined, occurrence: draft ? place.occurrence : undefined, tab} : place));
      }
    }
    changes.addEventListener("canReload", guard);
    return () => changes.removeEventListener("canReload", guard);
  }, [changes, saveError, place, draft, tab]);

  useEffect(() => {
    const saved = import.meta.env.MODE === "watch" && sessionStorage.getItem("dev-place");
    if (saved) {
      sessionStorage.removeItem("dev-place");
      const target: Place = JSON.parse(saved);
      void visit(target);
    }
  }, [api, changes]);

  async function selectMeeting(target: Extract<Place, {page: "meeting"}>) {
    const previous = selection.current;
    const {id, query, recording, shot} = target;
    const {next, hit} = await open(id, query, target.project, target.occurrence);
    revision.current++;
    setJump(hit || recording || shot ? {visit: revision.current, latest: next.recordings.at(-1)?.id, recording, hit, shot} : undefined);
    if (target.tab || previous !== next.meeting?.id) setTab(target.tab ?? "text");
    setShareThread(target.thread);
    return {...target, id: next.meeting?.id};
  }

  async function startRecording(id: string, expected?:RecordingSetup) {
    report("", undefined, "start");
    try {
      await api.record({id,expected});
      report("", id, "start");
    } catch (error) {
      report(requestError(error), id, "start");
    }
  }

  async function visit(destination: Place, start:RecordingStart = false, direction?: Direction, windowAction?:"reclaim"|"preserve") {
    if (navigating.current) return;
    if (pendingDockEdit() || pendingCorrection()) {
      if (start) report(translate("編集内容を保存またはキャンセルしてから録音を開始してください。"), undefined, "start");
      return;
    }
    navigating.current = true;
    setSwitching(true);
    try {
      const stack=direction ? await restorableHistory(history,direction,place,retainedDraft(api,workspace,placement.detached)) : history;
      let target=direction ? stack[direction].at(-1) : destination;
      if (!target) {setHistory(stack);return;}
      const inbox=target.page==="ai" && target.section==="inbox" ? target.agent : undefined;
      if (inbox) {
        if (place.page==="ai" && place.agent===inbox && dockKind(place,tab)==="agent") {
          showTasks();
          return true;
        }
        target={page:"ai",agent:inbox};
      }
      if (target.page==="ai" && target.agent && (!target.section || target.section==="chat") && target.thread===undefined) {
        target={...target,thread:await api.currentAgentThread({id:target.agent})};
      }
      const chat=chatLocation(target);
      if (chat && !inbox && !direction && !windowAction && placement.detached(chat)) return placement.open(chat);
      const saved = await flush();
      if (saved === "failed") return;
      const previous = place.page === "meeting"
        ? {...place, id: draft && saved === "idle" ? undefined : selection.current, tab,
          thread:tab==="chat" ? place.thread : undefined,position:tab==="chat" ? place.position : undefined} : place;
      const next = target.page === "meeting" ? await selectMeeting(target) : target;
      if (chat && (inbox || direction || windowAction==="reclaim")) await api.reclaimChat(chat);
      if (next.page !== "meeting") close();
      setHistory(remember(stack, previous, next, direction));
      if (inbox) showTasks();
      setPlace(next);
      if (!direction && next.page === "ai" && place.page !== "ai" && !(sidebarTab==="home" && (next.agent || next.section==="inbox"))) setSidebarTab("chat");
      if (window.innerWidth <= 650) setSidebar(false);
      if (start && next.page === "meeting" && next.id) await startRecording(next.id,start===true ? undefined : start);
      return true;
    } catch (error) {
      report(String(error));
    } finally {
      navigating.current = false;
      setSwitching(false);
    }
  }

  function travel(direction: Direction) {
    const target = history[direction].at(-1);
    if (target) void visit(target, false, direction);
  }

  function agentRemoved(agent: string) {
    setHistory(current => withoutAgent(current, agent));
    setPlace(current => current.page === "ai" && current.agent === agent ? {page: "ai"} : current);
  }

  function resolveThread(thread: string) {
    setPlace(current => {
      if (current !== place) return current;
      if (current.page === "ai" && (!current.section || current.section === "chat") && current.thread !== thread) return {...current,thread,position:undefined};
      if (current.page === "meeting" && tab === "chat" && current.thread !== thread) return {...current,thread,position:undefined};
      return current;
    });
  }

  function visitThread(thread:string,position?:number) {
    if (place.page!=="meeting" || selection.current!==state?.meeting?.id || navigating.current) return;
    const next={...place,tab:"chat",thread,position};
    const chat=chatLocation(next);
    if (chat && placement.detached(chat)) return placement.open(chat);
    setHistory(current=>remember(current,place,next));
    changeThread(value=>value+1);
    setShareThread(thread);
    setPlace(next);
  }

  function selectTab(next: string, thread?: string) {
    if (selection.current !== state?.meeting?.id || pendingCorrection()) return;
    setTab(next);
    setShareThread(thread);
    setPlace(current=>current.page==="meeting" ? {...current,tab:next,thread,position:undefined,
      shot: next === "images" ? current.shot : undefined, query: next === "text" ? current.query : undefined,
      recording: next === "text" ? current.recording : undefined} : current);
    if (next !== tab) setJump(undefined);
  }

  function visitShot(shot: string) {
    if (place.page !== "meeting" || !state?.meeting || !state.shots.some(item => item.id === shot && !item.hidden)) return;
    void visit({page:"meeting", id:state.meeting.id, tab:"images", shot});
  }

  return {
    state, place, placement, history, visit, travel, agentRemoved, resolveThread, sidebar, loadError, retryLoad,
    searchOpen, focusSearch:()=>setSearchOpen(true), closeSearch:()=>setSearchOpen(false),
    sidebarTab, setSidebarTab, toggleSidebar: () => setSidebar(open => !open),
    dock,split,
    navigate: (id?: string, start:RecordingStart = false) => visit({page: "meeting", id}, start),
    projects: (id?: string) => visit(projectPlace(workspace, id)),
    changeSchedule: (view:SchedulePlace) => setPlace(current => current.page==="schedule" ? view : current),
    changeProjectView: (view: ProjectPlace) => setPlace(current => current.page === "projects" && current.id === view.id ? view : current),
    openRecording: ({id, recording}: PendingRecording) => visit({page: "meeting", id, recording, tab: "text"}),
    page: display(state?.meeting), saveError, flush,
    detail: {switching, correctionInput, edit, tab, selectTab, shareThread, threadVisit, visitThread, visitShot, resolveThread, position:place.page==="meeting" ? place.position : undefined, jump, startRecording},
  };
}

export type WorkspaceNavigation = ReturnType<typeof useWorkspaceNavigation>;
