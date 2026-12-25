import { useEffect, useState } from "react";
import { sameOccurrence, type CalendarDirectoryRequests, type CalendarRequests, type Occurrence } from "../../contract/calendar";
import type { CalendarSource } from "../../contract/calendar-selection";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { useAgenda } from "./AgendaProvider";
import { AgendaHeading } from "./AgendaHeading";
import { AgendaRow } from "./AgendaRow";
import { incompleteCalendar } from "./coverage";
import { occurrenceKey } from "./event-time";
import { EventDetails } from "./EventDetails";
import { scheduleDay } from "./schedule-day";

type Props = {api: RequestClient<CalendarRequests & CalendarDirectoryRequests>; compact?: boolean; source?:CalendarSource; id?:string; today?:boolean};

export function Upcoming({api, id, compact, source, today}: Props) {
  const {events:upcoming, missing = [], error, settings, openSchedule, openMeeting} = useAgenda();
  const events = today && upcoming ? scheduleDay(Date.now(),upcoming).items : upcoming;
  const [expanded, expand] = useState(!id);
  const [selected, choose] = useState<Occurrence>();
  const current = selected && events?.find(item => sameOccurrence(item, selected));
  const limit = id ? 20 : 3;
  const [count, setCount] = useState(limit);
  const shown = events?.slice(0, count);
  const heading = translate(id ? "予定を紐付ける" : today ? "今日の予定" : "今後の予定");
  useEffect(() => { if (!current) choose(undefined); }, [current]);

  return <div className="agenda" aria-label={heading}>
    <AgendaHeading api={api} source={source} heading={heading} count={events?.length ?? 0} expanded={expanded} toggle={()=>expand(!expanded)}/>
    {expanded && <div className="agenda-list">
      {error || missing.length ? <div className="agenda-warning">
        {error ? <p role="alert">{error}</p> : <p role="status" className="calendar-incomplete">{incompleteCalendar(missing)}</p>}
        <button className="quiet" onClick={settings}>{translate("カレンダー設定を開く")}</button>
      </div>
        : !events?.length && <p>{translate(!events ? "読み込み中…" : today ? "今日これからの予定はありません" : "今後7日間に表示する予定はありません")}</p>}
      {shown?.map(item => <AgendaRow key={occurrenceKey(item)} item={item} api={api} compact={compact}
        linking={!!id} previewEnabled={!current} choose={()=>id ? choose(item) : openMeeting({event:item.event,start:item.start})}/>)}
      {events && shown && (!id || events.length > limit) && <div className="agenda-more">
        {!id && shown.length===events.length && <button onClick={openSchedule}>{translate("スケジュールを表示")}</button>}
        {shown.length < events.length && <button onClick={() => id ? setCount(shown.length + 20) : openSchedule()}>{translate("ほかの予定を表示（残り{0}件）", events.length - shown.length)}</button>}
        {count > limit && <button onClick={() => setCount(limit)}>{translate("表示を減らす")}</button>}
      </div>}
    </div>}
    {id && current && <EventDetails api={api} item={current} id={id} close={() => choose(undefined)}/>}
  </div>;
}
