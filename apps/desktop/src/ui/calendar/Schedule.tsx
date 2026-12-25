import { DayTimeline } from "./DayTimeline";
import { ChevronLeft, ChevronRight, RefreshCw } from "lucide-react";
import { sameOccurrence, type CalendarRequests } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { language, translate } from "../language";
import type { SchedulePlace } from "../navigation";
import { useAgenda } from "./AgendaProvider";
import { incompleteCalendar } from "./coverage";
import { occurrenceKey } from "./event-time";
import { EventDetails } from "./EventDetails";
import { scheduleDay } from "./schedule-day";
import "./schedule.css";

type Props = {
  api:RequestClient<CalendarRequests>; enabled:boolean; place:SchedulePlace;
  change:(place:SchedulePlace)=>void; select:(id:string)=>void;
};

export function Schedule({api,enabled,place,change,select}:Props) {
  const {events,gaps,missing,error,settings,reload,refreshing}=useAgenda();
  const {start,previous,next,canGoBack,canGoForward,items}=scheduleDay(place.day,events ?? []);
  const current=items.find(item=>place.occurrence && sameOccurrence(item,place.occurrence)) ?? items[0];
  const date=new Date(start).toLocaleDateString(language(),{year:"numeric",month:"short",day:"numeric",weekday:"short"});
  return <section className="panel agenda schedule">
    <div className="agenda-heading">
      <h1>{translate("スケジュール")}</h1>
      {enabled && <button className="icon" aria-label={translate("予定を更新")} aria-busy={refreshing}
        disabled={refreshing} onClick={()=>reload(true)}><RefreshCw/></button>}
    </div>
    <div className="schedule-day">
      <button aria-label={translate("前日")} disabled={!canGoBack} onClick={()=>change({page:"schedule",day:previous})}><ChevronLeft/></button>
      <h2 aria-live="polite">{date}</h2>
      <button aria-label={translate("翌日")} disabled={!canGoForward} onClick={()=>change({page:"schedule",day:next})}><ChevronRight/></button>
    </div>
    {(!enabled || error || !!missing?.length) && <div className="agenda-warning">
      {error ? <p role="alert">{error}</p> : !!missing?.length && <p role="status">{incompleteCalendar(missing)}</p>}
      <button onClick={settings}>{translate("カレンダー設定を開く")}</button>
    </div>}
    {enabled && !error && (current ? <div className="schedule-body" key={start}>
      <DayTimeline start={start} next={next} date={date} items={items} gaps={gaps} current={current}
        choose={item=>change({...place,occurrence:{event:item.event,start:item.start}})}/>
      <EventDetails key={occurrenceKey(current)} api={api} item={current} select={select}/>
    </div> : <p role="status">{translate(events ? "この日に表示する予定はありません" : "読み込み中…")}</p>)}
  </section>;
}
