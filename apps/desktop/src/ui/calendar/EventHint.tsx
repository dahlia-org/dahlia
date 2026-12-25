import { EventStatus } from "./EventStatus";
import { CalendarClock, DoorOpen, MapPin, Video } from "lucide-react";
import { useLayoutEffect, useRef } from "react";
import type { AgendaItem, CalendarRequests } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { useEventPreview } from "./event-preview";
import { eventDuration, eventTime } from "./event-time";

type Props = {api:RequestClient<CalendarRequests>; id:string; anchor:HTMLElement; item:AgendaItem; service?:string; dismiss:()=>void};

export function EventHint({api, id, anchor, item, service, dismiss}: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const {preview, error} = useEventPreview(api, item);
  useLayoutEffect(()=>{
    const card = ref.current!;
    function place() {
      const row = anchor.getBoundingClientRect();
      const width = card.offsetWidth, height = card.offsetHeight;
      const nextToRow = row.right + width + 20 <= innerWidth;
      const left = nextToRow ? row.right + 10 : row.left;
      const top = nextToRow ? row.top : row.bottom + height + 16 <= innerHeight ? row.bottom + 6 : row.top - height - 6;
      card.style.left = `${Math.max(8,Math.min(left, innerWidth-width-8))}px`;
      card.style.top = `${Math.max(8,Math.min(top, innerHeight-height-8))}px`;
    }
    function escape(event:KeyboardEvent) { if (event.key === "Escape") dismiss(); }
    card.showPopover();
    place();
    const resize = new ResizeObserver(place);
    resize.observe(card);
    window.addEventListener("keydown", escape);
    window.addEventListener("scroll", dismiss, true);
    window.addEventListener("resize", dismiss);
    window.addEventListener("blur", dismiss);
    return ()=>{
      resize.disconnect();
      window.removeEventListener("keydown", escape);
      window.removeEventListener("scroll", dismiss, true);
      window.removeEventListener("resize", dismiss);
      window.removeEventListener("blur", dismiss);
      if (card.matches(":popover-open")) card.hidePopover();
    };
  }, [anchor, dismiss]);
  const location = preview?.location.trim();
  return <div id={id} ref={ref} popover="manual" role="tooltip" className="event-hint">
    <div><strong dir="auto">{item.title}</strong>{!item.allDay && <small>{eventDuration(item)}</small>}</div>
    <div><CalendarClock/><time>{eventTime(item)}</time><EventStatus item={item} mode="detail"/></div>
    {service && <div><Video/><bdi>{service}</bdi></div>}
    {location && !/^https?:/i.test(location) && <div><MapPin aria-label={translate("場所")}/><bdi>{location}</bdi></div>}
    {!!preview?.rooms?.length && <div><DoorOpen aria-label={translate("会議室")}/><bdi>{preview.rooms.join(" · ")}</bdi></div>}
    {preview?.description && <section dir="auto">{preview.description}</section>}
    {error && <small>{translate("予定の詳細を取得できませんでした。")}</small>}
  </div>;
}
