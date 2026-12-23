import { useState } from "react";
import { Video } from "lucide-react";
import { canJoinAndRecord, sameOccurrence, type CalendarRequests, type LinkedEventInfo } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { date } from "../time";
import { useAgenda } from "./AgendaProvider";
import { eventTime } from "./event-time";
import { JoinRecording } from "./JoinRecording";
import { LinkedAttendees } from "./LinkedAttendees";

type Props = {api:RequestClient<CalendarRequests>; id:string; linked:LinkedEventInfo; enabled:boolean; trashed:boolean};

export function LinkedEvent({api, id, linked, enabled, trashed}: Props) {
  const {events, error, reload} = useAgenda();
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState("");
  const item = enabled ? events?.find(entry => sameOccurrence(entry, linked)) : undefined;
  const {event, start} = linked;
  const host = item?.host;
  const unavailable = enabled && !item && linked.end > Date.now() && (events || error);

  async function run(action: () => Promise<void>) {
    setBusy(true);
    setFailure("");
    try { await action(); }
    catch (reason) { setFailure(requestError(reason)); reload(); }
    finally { setBusy(false); }
  }

  return <div className="linked-event">
    <time>{item ? eventTime(item) : date(start)}</time><strong>{item?.title ?? linked.title}</strong>
    {!!linked.invited && <LinkedAttendees key={JSON.stringify([id,event,start])} api={api} id={id} event={event} start={start} count={linked.invited}/>}
    {unavailable && !failure && <small role="status">{error ?? translate("予定が見つかりません。カレンダーを確認してください。")}</small>}
    {failure && <p role="alert">{failure}</p>}
    <div className="actions">
      {host && <button disabled={busy} aria-description={host} onClick={()=>run(()=>api.openEvent({id, target:{event, start, host}}))}>
        <Video/>{translate("{0} を開く", host)}</button>}
      {unavailable && <button disabled={busy} onClick={()=>{setFailure(""); reload(true);}}>{translate("予定を更新")}</button>}
      <button className="quiet" disabled={busy} onClick={()=>run(()=>api.unlinkEvent({id}))}>{translate("予定との紐付けを解除")}</button>
    </div>
    {!trashed && canJoinAndRecord(item) && <JoinRecording api={api} occurrence={item} host={item.host} id={id} disabled={busy} run={run}/>}
  </div>;
}
