import { ChevronRight, Clock3, Video } from "lucide-react";
import { useCallback, useEffect, useId, useRef, useState } from "react";
import type { AgendaItem, CalendarRequests } from "../../contract/calendar";
import { meetingLinkService } from "../../contract/meeting-links";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { EventHint } from "./EventHint";
import { eventStatus, eventTime } from "./event-time";

type Props = {item:AgendaItem; api:RequestClient<CalendarRequests>; compact?:boolean; previewEnabled:boolean; choose:()=>void};

export function AgendaRow({item, api, compact, previewEnabled, choose}: Props) {
  const anchor = useRef<HTMLButtonElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const [visible, show] = useState(false);
  const hint = useId();
  const status = eventStatus(item);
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
  return <>
    <button ref={anchor} className="agenda-item" aria-haspopup="dialog" aria-describedby={visible ? hint : undefined}
      onPointerEnter={event=>{if (event.pointerType !== "touch") schedule();}} onPointerLeave={dismiss}
      onFocus={event=>{if (event.currentTarget.matches(":focus-visible")) schedule();}} onBlur={dismiss}
      onKeyDown={event=>{if (event.key === "Escape") dismiss();}} onClick={()=>{dismiss(); choose();}}>
      <span className="agenda-caption">
        <time>{eventTime(item)}{status && <em>{status}</em>}</time>
        <strong>{item.title}</strong>
      </span>
      {item.autoRecord && <Clock3 className="reserved" aria-label={translate("録音予約済み")}/>}
      {service && <span className="agenda-service"><Video aria-label={translate("通話リンクあり")}/>{!compact && <bdi>{service}</bdi>}</span>}
      {!compact && <ChevronRight/>}
    </button>
    {visible && previewEnabled && anchor.current && <EventHint api={api} id={hint} anchor={anchor.current} item={item} service={service} dismiss={dismiss}/>}
  </>;
}
