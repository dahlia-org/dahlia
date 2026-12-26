import type { Occurrence } from "../contract/calendar";
import { useEffect, useEffectEvent, useRef, useState } from "react";
import type { Client, State } from "../contract/api";
import type { PendingMeetingEdit } from "../contract/library";
import { applyEdit } from "./recovery/meeting-changes";
import type { ActivitySnapshot, MeetingSnapshot, WorkspaceOverview } from "../contract/workspace";
import { translate } from "./language";
import { latestRequest, observeWorkspace, refreshMeeting } from "./workspace-changes";

type WorkspaceClient = Pick<Client, "overview" | "activity" | "meeting" | "draft" | "locateLine">;

export function useWorkspaceData(api: WorkspaceClient, changes: EventTarget, workspace: string, report: (message: string) => void) {
  const [overview, setOverview] = useState<WorkspaceOverview>();
  const [activity, setActivity] = useState<ActivitySnapshot>();
  const [loadError, setLoadError] = useState("");
  const [detail, setDetail] = useState<MeetingSnapshot>();
  const [libraryRevision, updateLibrary] = useState(0);
  const [searchRevision, updateSearch] = useState(0);
  const [pendingRevision, updatePending] = useState(0);
  const [requests] = useState(() => ({overview: latestRequest(), activity: latestRequest(), detail: latestRequest()}));
  const selection = useRef<string | undefined>(undefined);
  const opening = useRef<{id?: string; changed: boolean} | undefined>(undefined);
  const fail = (reason: unknown) => report(String(reason));
  const refreshFailed = useEffectEvent((reason: unknown) => {
    if (overview && activity) fail(reason);
    else setLoadError(String(reason));
  });

  async function refresh(id = selection.current) {
    if (!id || id !== selection.current) return;
    await requests.detail.run(() => api.meeting({id}), setDetail, fail);
  }

  function initialize() {
    setLoadError("");
    const failed = (reason: unknown) => setLoadError(String(reason));
    void requests.overview.run(() => api.overview({}), setOverview, failed);
    void requests.activity.run(() => api.activity({}), setActivity, failed);
  }

  useEffect(() => {
    const unsubscribe = observeWorkspace(changes, change => {
      const {kind} = change;
      const meetingsChanged = kind === "meeting" || kind === "meetings";
      if (opening.current && refreshMeeting(change, opening.current.id)) opening.current.changed = true;
      if (refreshMeeting(change, selection.current)) void refresh();
      if (kind === "preferences" || kind === "recentChatModel" || kind === "projects") void requests.overview.run(() => api.overview({}), setOverview, refreshFailed);
      if (meetingsChanged || kind === "projects" || kind === "recordings") updateLibrary(value => value + 1);
      if (kind === "content" || kind === "ranking" || kind === "canvas" || kind === "recordings") updateSearch(value => value + 1);
      if (kind === "recordings" || kind === "pending" || meetingsChanged) updatePending(value => value + 1);
      if (kind === "recordingStatus" || kind === "recordings" || kind === "summaries" ||
          kind === "pending" || meetingsChanged || kind === "canvas") {
        void requests.activity.run(() => api.activity({}), setActivity, refreshFailed);
      }
    });
    initialize();
    return () => {
      unsubscribe();
      for (const request of Object.values(requests)) request.cancel();
    };
  }, [api, changes, requests]);

  async function open(id?: string, query?: string, project?: string, occurrence?:Occurrence) {
    const pending = {id, changed: false};
    opening.current = pending;
    try {
      const [next, hit] = await Promise.all([
        id ? api.meeting({id}) : api.draft({project,occurrence}),
        id && query ? api.locateLine({id, query}) : null,
      ]);
      requests.detail.cancel();
      selection.current = next.meeting?.id;
      setDetail(next);
      if (pending.changed) void refresh();
      return {next, hit};
    } finally { opening.current = undefined; }
  }

  function close() {
    requests.detail.cancel();
    selection.current = undefined;
    setDetail(undefined);
  }

  function saved(page: PendingMeetingEdit) {
    if (!detail?.metadata && !page.title.trim() && !page.note.trim()) {
      void refresh(page.id);
      return;
    }
    const title = page.title.trim() || translate("新しいミーティング");
    if (!detail?.metadata || page.only !== "note" && detail.meeting?.title !== title) {
      updateLibrary(value => value + 1);
      setActivity(previous => previous?.titles[page.id] ? {...previous, titles:{...previous.titles,[page.id]:title}} : previous);
    } else updateSearch(value => value + 1);
    setDetail(previous => previous?.meeting?.id === page.id ? {...previous,meeting:applyEdit(previous.meeting, {...page, title})} : previous);
    if (!detail?.metadata) void refresh(page.id);
  }

  const state: State | undefined = overview && activity && {
    workspace, meeting:null, errors:[], shots:[], recordings:[], ...detail, ...activity, ...overview,
    libraryRevision, searchRevision, pendingRevision,
  };
  return {state, selection, open, close, saved, loadError, retryLoad: initialize};
}
