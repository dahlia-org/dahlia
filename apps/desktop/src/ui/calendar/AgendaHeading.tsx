import { ArrowUpRight, CalendarDays, ChevronDown, ChevronRight, RefreshCw } from "lucide-react";
import { useState } from "react";
import type { CalendarDirectoryRequests } from "../../contract/calendar";
import { includesCalendar, type CalendarProvider, type CalendarSource } from "../../contract/calendar-selection";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { useAgenda } from "./AgendaProvider";
import { calendarName } from "./coverage";

type Props = {api:RequestClient<CalendarDirectoryRequests>; source?:CalendarSource; heading:string; expanded:boolean; toggle:()=>void};

export function AgendaHeading({api, source, heading, expanded, toggle}: Props) {
  const {events, reload, refreshing} = useAgenda();
  const [opening, setOpening] = useState<CalendarProvider>();
  const [failure, setFailure] = useState("");
  async function open(provider: CalendarProvider) {
    setOpening(provider);
    setFailure("");
    try { await api.openCalendarSource({provider}); }
    catch (reason) { setFailure(requestError(reason)); }
    finally { setOpening(undefined); }
  }
  return <>
    <div className="agenda-heading">
      <button aria-expanded={expanded} onClick={toggle}>
        <CalendarDays/>{heading}{!!events?.length && <span>{events.length}</span>}{expanded ? <ChevronDown/> : <ChevronRight/>}
      </button>
      {source && <div className="agenda-sources">
        {(["mac", "google"] as const).filter(provider=>includesCalendar(source, provider)).map(provider=>{
          const name = calendarName(provider);
          const label = translate("{0} を開く", name);
          return <button key={provider} aria-label={label} disabled={!!opening} onClick={()=>open(provider)}>
            {name}<ArrowUpRight/>
          </button>;
        })}
      </div>}
      {expanded && <button className="icon" aria-label={translate("予定を更新")}
        disabled={refreshing} aria-busy={refreshing} onClick={()=>{setFailure(""); reload(true);}}><RefreshCw/></button>}
    </div>
    {failure && <p role="alert">{failure}</p>}
  </>;
}
