import { useState } from "react";
import { sameOccurrence, type CalendarRequests, type LinkedEventInfo, type Occurrence } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { date } from "../time";
import { useAgenda } from "./AgendaProvider";
import { eventTime } from "./event-time";
import { Attendance, EventBody, EventControls } from "./EventDetails";
import { LinkedAttendees } from "./LinkedAttendees";

type Props = {api:RequestClient<CalendarRequests>; id:string; linked:LinkedEventInfo | Occurrence; enabled:boolean; trashed:boolean};

export function LinkedEvent({api, id, linked, enabled, trashed}: Props) {
  const {events, error, reload} = useAgenda();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState("");
  const item = enabled ? events?.find(entry => sameOccurrence(entry, linked)) : undefined;
  const {event, start} = linked;
  const saved = "title" in linked;
  const unavailable = enabled && !item && (!saved || linked.end > Date.now()) && (events || error);

  async function run(action: () => Promise<void>) {
    setBusy(true);
    setFailure("");
    try { await action(); }
    catch (reason) { setFailure(requestError(reason)); reload(); }
    finally { setBusy(false); }
  }

  return <div className="linked-event">
    <time>{item ? eventTime(item) : date(start)}{item && <Attendance api={api} item={item} busy={busy} run={run} reservable={!trashed}/>}</time><strong>{item?.title ?? (saved && linked.title)}</strong>
    {item && <EventControls api={api} item={item} busy={busy} run={run} reservable={!trashed} id={saved ? id : undefined}/>}
    {unavailable && !failure && <small role="status">{error ?? translate("予定が見つかりません。カレンダーを確認してください。")}</small>}
    {failure && <p role="alert">{failure}</p>}
    <div className="actions">
      {unavailable && <button disabled={busy} onClick={()=>{setFailure(""); reload(true);}}>{translate("予定を更新")}</button>}
      {saved && <button className="quiet" disabled={busy} onClick={()=>run(()=>api.unlinkEvent({id}))}>{translate("予定との紐付けを解除")}</button>}
    </div>
    {item && <EventBody api={api} item={item}/>}
    {saved && !!linked.invited && <LinkedAttendees key={JSON.stringify([id,event,start])} api={api} id={id} event={event} start={start} count={linked.invited}/>}
  </div>;
}
