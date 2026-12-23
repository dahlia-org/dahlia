import { ArrowUpRight, CalendarClock, DoorOpen, MapPin, Users, Video, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { canJoinAndRecord, type AgendaItem, type CalendarRequests } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { useAgenda } from "./AgendaProvider";
import { JoinRecording } from "./JoinRecording";
import { useEventPreview } from "./event-preview";
import { eventStatus, eventTime } from "./event-time";

type Props = {
  api: RequestClient<CalendarRequests>;
  item: AgendaItem;
  id?: string;
  close: () => void;
  select?: (meeting: string) => void;
};

export function EventDetails({api, item, id, close, select}: Props) {
  const {event, start, host, autoRecord} = item;
  const dialog = useRef<HTMLDialogElement>(null);
  const {preview, error:previewError} = useEventPreview(api, item);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const {reload} = useAgenda();
  const status = eventStatus(item);

  useEffect(() => {
    const element = dialog.current!;
    element.showModal();
    return () => element.close();
  }, []);

  async function run(action: () => Promise<void>) {
    setError("");
    setBusy(true);
    try { await action(); }
    catch (reason) { setError(requestError(reason)); reload(); }
    finally { setBusy(false); }
  }

  function opened(meeting: string) {
    if (!dialog.current?.open) return;
    close();
    select?.(meeting);
  }

  return <dialog ref={dialog} className="event-sheet" aria-label={translate("予定の詳細")}
    onCancel={event => { event.preventDefault(); if (!busy) close(); }}>
    <div className="event-heading">
      <time><CalendarClock/>{eventTime(item)}{status && <em>{status}</em>}</time>
      <button className="icon" aria-label={translate("閉じる")} disabled={busy} onClick={close}><X/></button>
    </div>
    <h2>{item.title}</h2>
    {item.hasCalendarPage && <button className="quiet calendar-page" disabled={busy}
      onClick={()=>run(()=>api.openCalendarPage({event,start}))}>
      {translate(item.provider==="google" ? "Google カレンダーで開く" : "カレンダーで開く")}<ArrowUpRight/>
    </button>}
    <div className="event-body">
      {!preview && !previewError && <p role="status">{translate("読み込み中…")}</p>}
      {previewError && <p role="alert">{previewError}</p>}
      {preview?.location && <p><MapPin aria-label={translate("場所")}/>{preview.location}</p>}
      {!!preview?.rooms?.length && <p><DoorOpen aria-label={translate("会議室")}/>{preview.rooms.join(" · ")}</p>}
      {preview?.participants && <p><Users aria-label={translate("参加者")}/>{preview.participants}</p>}
      {preview?.description && <div className="event-description">{preview.description}</div>}
    </div>
    {!id && !item.allDay && (autoRecord || start > Date.now()) && <label>
      <input type="checkbox" disabled={busy} checked={autoRecord} onChange={() => run(async () => {
        await api.autoRecord({event, start, enabled:!autoRecord});
        reload();
      })}/>{translate("今回のみ自動録音（アプリ起動中）")}
    </label>}
    {error && <p role="alert">{error}</p>}
    <div className="event-actions">
      <button disabled={busy} onClick={() => run(async () => opened(await api.eventMeeting({id, event, start})))}>
        {translate(id ? "予定を紐付ける" : "会議を開く")}</button>
      {host && <button className="join" disabled={busy} aria-description={host} onClick={() => run(() => api.joinEvent({event, start, host}))}>
        <Video/>{translate("会議に参加")}<span>{host}</span>
      </button>}
    </div>
    {!id && canJoinAndRecord(item) && <JoinRecording api={api} occurrence={item} host={item.host} disabled={busy} run={run} opened={opened}/>}
  </dialog>;
}
