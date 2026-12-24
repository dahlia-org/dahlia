import { EventStatus } from "./EventStatus";
import { ChevronRight, Clock3, Video } from "lucide-react";
import { useCallback, useEffect, useId, useRef, useState } from "react";
import type { AgendaItem, CalendarRequests } from "../../contract/calendar";
import { meetingLinkService } from "../../contract/meeting-links";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { EventHint } from "./EventHint";
import { eventTime } from "./event-time";

type Props = {item:AgendaItem; api:RequestClient<CalendarRequests>; compact?:boolean; linking:boolean; previewEnabled:boolean; choose:()=>void};

export function AgendaRow({item, api, compact, linking, previewEnabled, choose}: Props) {
  const anchor = useRef<HTMLDivElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const [visible, show] = useState(false);
  const hint = useId();
  const service = item.host && (meetingLinkService(item.host)?.name ?? item.host);
  const dismiss = useCallback(()=>{
    clearTimeout(timer.current);
    show(false);
  }, []);
  useEffect(()=>{
    if (!previewEnabled) dismiss();
    return ()=>clearTimeout(timer.current);
  }, [previewEnabled, dismiss]);
  function schedule() {
    if (!compact || !previewEnabled || visible) return;
    clearTimeout(timer.current);
    timer.current = setTimeout(()=>{
      if (anchor.current?.isConnected && !document.querySelector("dialog[open]")) show(true);
    }, 450);
  }
  const row = <button className="agenda-item" aria-haspopup={linking ? "dialog" : undefined} aria-describedby={visible ? hint : undefined}
      onPointerEnter={event=>{if (event.pointerType !== "touch") schedule();}} onPointerLeave={dismiss}
      onFocus={event=>{if (event.currentTarget.matches(":focus-visible")) schedule();}} onBlur={dismiss}
      onKeyDown={event=>{if (event.key === "Escape") dismiss();}} onClick={()=>{dismiss(); choose();}}>
      <span className="agenda-caption">
        <time>{eventTime(item, compact)}{!compact && <EventStatus item={item}/>}</time>
        {compact && <EventStatus item={item}/>}
        <strong>{item.title}</strong>
      </span>
      {item.autoRecord && <Clock3 className="reserved" aria-label={translate("録音予約済み")}/>}
      {!compact && service && <span className="agenda-service"><Video aria-label={translate("通話リンクあり")}/><bdi>{service}</bdi></span>}
      {!compact && <ChevronRight/>}
    </button>;
  if (!compact) return row;
  return <div ref={anchor} className="agenda-row">
    {row}
    {item.host && <AgendaJoin api={api} item={item} host={item.host}/>}
    {visible && previewEnabled && anchor.current && <EventHint api={api} id={hint} anchor={anchor.current} item={item} service={service} dismiss={dismiss}/>}
  </div>;
}

function AgendaJoin({api, item, host}: Pick<Props,"api"|"item"> & {host:string}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  async function join() {
    setBusy(true);
    setError("");
    try { await api.joinEvent({event:item.event, start:item.start, host}); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  return <>
    <button className="agenda-join" disabled={busy} aria-description={host} onClick={join}>{translate("参加")}</button>
    {error && <p role="alert">{error}</p>}
  </>;
}
