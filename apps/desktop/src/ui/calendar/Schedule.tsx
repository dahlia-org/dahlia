import { ChevronLeft, ChevronRight, RefreshCw } from "@lucide/solid";
import { createEffect, createMemo, For, Show, untrack } from "solid-js";
import { sameOccurrence, type AgendaItem, type Occurrence } from "../../contract/calendar";
import { createLanguage, createTranslator } from "../language";
import type { SchedulePlace } from "../navigation";
import { clock } from "../time";
import { EventStatus } from "./Agenda";
import { incompleteCalendar } from "./coverage";
import { eventDuration, occurrenceKey } from "./event-time";
import { EventDetails } from "./LinkedEvent";
import { dayBands, dayPosition, hour, hourHeight, scheduleDay } from "./schedule-day";
import "./schedule.css";

type Props=Pick<Parameters<typeof EventDetails>[0],"api"|"agenda"|"plan"|"join"|"blocked"|"busy"> & {
  enabled:boolean;place:SchedulePlace;change:(place:SchedulePlace)=>void;open:(slot:Occurrence)=>void;
};

export function Schedule(props:Props) {
  const {agenda}=props;
  const t=createTranslator(),language=createLanguage();
  const day=createMemo(()=>scheduleDay(props.place.day,agenda.page()?.events ?? []));
  const current=createMemo(()=>{
    const {occurrence}=props.place;
    return day().items.find(item=>occurrence && sameOccurrence(item,occurrence)) ?? day().items[0];
  });
  const date=()=>new Date(day().start).toLocaleDateString(language(),{year:"numeric",month:"short",day:"numeric",weekday:"short"});
  const missing=()=>{language();const providers=agenda.page()?.missing;return providers?.length ? incompleteCalendar(providers) : "";};
  function choose({event,start}:AgendaItem) {
    props.change({page:"schedule",day:day().start,occurrence:{event,start}});
  }
  return <section class="panel agenda schedule">
    <div class="agenda-heading">
      <h1>{t("スケジュール")}</h1>
      {props.enabled && <button class="icon" aria-label={t("予定を更新")} aria-busy={agenda.refreshing() ? "true":"false"}
        disabled={agenda.refreshing() || agenda.replying()} onClick={()=>agenda.reload(true)}><RefreshCw/></button>}
    </div>
    <div class="schedule-day">
      <button aria-label={t("前日")} disabled={!day().canGoBack} onClick={()=>props.change({page:"schedule",day:day().previous})}><ChevronLeft/></button>
      <h2 aria-live="polite">{date()}</h2>
      <button aria-label={t("翌日")} disabled={!day().canGoForward} onClick={()=>props.change({page:"schedule",day:day().next})}><ChevronRight/></button>
    </div>
    <Show when={!props.enabled || agenda.failed() || missing()}><div class="agenda-warning">
      {agenda.failed() ? <p role="alert">{t("予定を取得できません。カレンダーの選択と接続を確認してください。")}</p> :
        missing() && <p role="status">{missing()}</p>}
      <button onClick={()=>void agenda.settings()}>{t("カレンダー設定を開く")}</button>
    </div></Show>
    <Show when={props.enabled && !agenda.failed()}>
      <Show when={current()} fallback={<p role="status">{t(agenda.page() ? "この日に表示する予定はありません" : "読み込み中…")}</p>}>{item=>
        <div class="schedule-body">
          <Show when={day().start} keyed>{start=>
            <Timeline start={start} day={day()} date={date()} gaps={agenda.page()?.gaps} current={item()} choose={choose}/>}
          </Show>
          <Show when={occurrenceKey(item())} keyed>{_key=>
            <article class="event-sheet" aria-label={t("予定の詳細")}>
              <EventDetails api={props.api} item={item()} agenda={agenda} busy={props.busy} blocked={props.blocked}
                join={props.join} plan={props.plan} open={()=>props.open({event:item().event,start:item().start})}/>
            </article>}
          </Show>
        </div>}
      </Show>
    </Show>
  </section>;
}

function Timeline(props:{start:number;day:ReturnType<typeof scheduleDay>;date:string;gaps:Parameters<typeof dayBands>[3];current:AgendaItem;choose:(item:AgendaItem)=>void}) {
  const t=createTranslator(),language=createLanguage();
  const start=untrack(()=>props.start),next=untrack(()=>props.day.next);
  const time=(value:number)=>{language();return clock(value);};
  const bands=createMemo(()=>dayBands(props.day.items,start,next,props.gaps));
  let grid!:HTMLDivElement;
  createEffect(()=>true,()=>{
    const initial=untrack(()=>bands().find(band=>band.item===props.current) ?? bands().find(band=>"event" in band.item));
    grid.scrollTop=Math.max(0,(initial?.top ?? 8*hourHeight)-hourHeight);
  });
  return <div class="schedule-timeline" aria-label={props.date}>
    <For each={props.day.items.filter(item=>item.allDay)} keyed={occurrenceKey}>{item=>
      <button class="day-all" aria-pressed={props.current===item() ? "true":"false"} onClick={()=>props.choose(item())}>
        <EventStatus item={item()} mode="dot"/>{t("終日")} <strong>{item().title}</strong>
      </button>}
    </For>
    <div class="day-scroll" ref={grid}>
      <div class="day-hours" style={{height:dayPosition(next,start)+"px"}}>
        {Array.from({length:Math.ceil((next-start)/hour)},(_,index)=>
          <div class="day-hour" aria-hidden="true" style={{top:index*hourHeight+"px"}}><span>{time(start+index*hour)}</span></div>)}
        <For each={bands()} keyed={band=>"event" in band.item ? occurrenceKey(band.item) : "gap-"+band.item.start}>{band=>{
          const position=()=>({left:100*band().column/band().columns+"%",width:"calc("+100/band().columns+"% - 2px)"});
          const event=()=>{const item=band().item;return "event" in item && item;};
          return <Show when={event()} fallback={<span class="schedule-gap" style={{...position(),top:band().top+band().height/2+"px"}}>
            <span>{t("空き {0}",eventDuration(band().item))}</span>
          </span>}>{item=>
            <button class="day-band" data-short={band().height<40 ? "true":"false"} aria-pressed={item()===props.current ? "true":"false"}
              onClick={()=>props.choose(item())} style={{...position(),top:band().top+"px",height:band().height-2+"px"}}>
              <EventStatus item={item()} mode="dot"/><strong>{item().title}</strong>
              <time>{time(item().start)}–{time(item().end)}</time>
            </button>}
          </Show>;
        }}</For>
      </div>
    </div>
  </div>;
}
