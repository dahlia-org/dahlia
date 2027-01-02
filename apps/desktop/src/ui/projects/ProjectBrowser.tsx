import { createEffect, createMemo, For, Show } from "solid-js";
import { CalendarDays, FileText, ChevronLeft, ChevronRight, List, X } from "@lucide/solid";
import type { Client } from "../../contract/api";
import { projectPageSize, unassigned } from "../../contract/library";
import { clickedBackdrop } from "../dialog-backdrop";
import { createLanguage, createTranslator } from "../language";
import type { ProjectPlace } from "../navigation";
import { clock, date } from "../time";
import { rememberProjectMode } from "./display-mode";
import { libraryQuery } from "./library-query";
import { firstWeekday, monthCells, monthStart } from "./month";

type Props={
  api:Pick<Client,"projectMonth"|"projectMeetings">;changes:EventTarget;workspace:string;
  id:string;color?:string;place:ProjectPlace;change:(place:ProjectPlace)=>void;open:(id:string)=>void;
};

export function ProjectBrowser(props:Props) {
  const t=createTranslator(),locale=createLanguage();
  const month=createMemo(()=>props.place.month);
  const day=createMemo(()=>props.place.day);
  const setMonth=(month?:number)=>props.change({...props.place,month,day:undefined,offset:0});
  function mode(calendar:boolean) {
    if (calendar===(month()!==undefined)) return;
    rememberProjectMode(props.workspace,calendar);
    setMonth(calendar ? monthStart(Date.now()) : undefined);
  }
  return <div class="project-browser" data-color={props.color}>
    <div class="project-toolbar">
      <Show when={month()!==undefined} fallback={<h3>{t(props.id===unassigned ? "ミーティング一覧" : "プロジェクトの会議")}</h3>}>
        <div class="month-picker">
          <strong aria-live="polite">{new Date(month()!).toLocaleDateString(locale(),{year:"numeric",month:"long"})}</strong>
          <button class="quiet" aria-label={t("前の月")} onClick={()=>setMonth(monthStart(month()!,-1))}><ChevronLeft/></button>
          <button class="quiet" disabled={month()===monthStart(Date.now())} onClick={()=>setMonth(monthStart(Date.now()))}>{t("今月")}</button>
          <button class="quiet" aria-label={t("次の月")} onClick={()=>setMonth(monthStart(month()!,1))}><ChevronRight/></button>
        </div>
      </Show>
      <div class="project-mode" role="group" aria-label={t("会議の表示方法")}>
        <button aria-pressed={month()===undefined ? "true" : "false"} onClick={()=>mode(false)}><List/>{t("一覧")}</button>
        <button aria-pressed={month()!==undefined ? "true" : "false"} onClick={()=>mode(true)}><CalendarDays/>{t("月表示")}</button>
      </div>
    </div>
    <Show when={month()===undefined ? undefined : {start:month()!}} keyed fallback={<MeetingList {...props}/>}>{value=>
      <Calendar {...props} month={value.start}/>}
    </Show>
    <Show when={day()!==undefined}>
      <DayDialog {...props} day={day()!} close={()=>setMonth(month())}/>
    </Show>
  </div>;
}

function Calendar(props:Props & {month:number}) {
  const t=createTranslator(),locale=createLanguage();
  const days=libraryQuery(props.changes,()=>props.api.projectMonth({id:props.id,month:props.month}));
  const first=firstWeekday(window.navigator.language);
  const cells=createMemo(()=>monthCells(props.month,days.data() ?? [],first));
  const weekday=createMemo(()=>new Intl.DateTimeFormat(locale(),{weekday:"short"}));
  const full=createMemo(()=>new Intl.DateTimeFormat(locale(),{dateStyle:"full"}));
  const today=new Date().toDateString();
  return <>
    <Show when={days.error()}><p role="alert">{days.error()} <button onClick={days.refresh}>{t("再試行")}</button></p></Show>
    <Show when={days.data()} fallback={!days.error() && <p role="status">{t("読み込み中…")}</p>}>{rows=><>
      <div class="project-month">
        <For each={cells().slice(0,7)} keyed={cell=>cell.date.getDay()}>{cell=>
          <span class="month-weekday">{weekday().format(cell().date)}</span>}
        </For>
        <For each={cells()} keyed={cell=>cell.date.getTime()}>{cell=>{
          const label=()=>full().format(cell().date);
          const open=()=>props.change({...props.place,day:cell().date.getTime(),offset:0});
          return <div class="month-cell" data-outside={cell().inMonth ? undefined : "true"}
            aria-current={cell().date.toDateString()===today ? "date" : undefined}>
            <Show when={cell().entry} fallback={<span class="day-number"><span>{cell().date.getDate()}</span></span>}>{entry=><>
              <button class="day-number" onClick={open} aria-haspopup="dialog"
                aria-label={t("{0} の会議をすべて表示（{1} 件）",label(),entry().count)}>
                <span>{cell().date.getDate()}</span><small>{entry().count}</small>
              </button>
              <For each={entry().meetings} keyed={row=>row.id}>{row=>
                <button class="day-meeting" aria-label={label()+" "+clock(row().date)+" "+row().title}
                  aria-description={clock(row().date)+" · "+row().title} onClick={()=>props.open(row().id)}>
                  <bdi class="truncate">{row().title}</bdi>
                </button>}
              </For>
              <Show when={entry().count>entry().meetings.length}>
                <button class="day-more" onClick={open} aria-haspopup="dialog">{t("ほか {0} 件",entry().count-entry().meetings.length)}</button>
              </Show>
            </>}</Show>
          </div>;
        }}</For>
      </div>
      <Show when={!rows().length}><p class="month-empty" role="status">{t("この月の会議はありません。")}</p></Show>
    </>}</Show>
  </>;
}

function DayDialog(props:Props & {day:number;close:()=>void}) {
  const t=createTranslator(),locale=createLanguage();
  let dialog!:HTMLDialogElement;
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  return <dialog ref={dialog} class="project-day" aria-labelledby="project-day-title"
    onCancel={event=>{event.preventDefault();props.close();}} onClick={event=>{if (clickedBackdrop(event)) props.close();}}>
    <div class="day-heading">
      <h3 id="project-day-title">{new Date(props.day).toLocaleDateString(locale(),{dateStyle:"full"})}</h3>
      <button class="quiet" aria-label={t("閉じる")} onClick={props.close}><X/></button>
    </div>
    <MeetingList {...props} open={id=>{dialog.close();props.open(id);}}/>
  </dialog>;
}

function MeetingList(props:Props) {
  return <Show when={props.place} keyed>{place=><MeetingPage {...props} place={place}/>}</Show>;
}

export function MeetingPage(props:Pick<Props,"changes"|"place"|"id"|"open"|"change"> & {api:Pick<Client,"projectMeetings">;menu?:boolean;current?:string}) {
  const t=createTranslator();
  const {day,offset=0}=props.place;
  const page=libraryQuery(props.changes,()=>props.api.projectMeetings({id:props.id,day,offset}));
  const move=(direction:number)=>props.change({...props.place,offset:offset+direction*projectPageSize});
  return <>
    <Show when={page.error()}><p role="alert">{page.error()} <button onClick={page.refresh}>{t("再試行")}</button></p></Show>
    <Show when={page.data()} fallback={!page.error() && <p role="status">{t("読み込み中…")}</p>}>{rows=><>
      <Show when={offset || rows().more}><div class="paging">
        <button disabled={!offset} onClick={()=>move(-1)}>{t("前へ")}</button>
        <Show when={rows().items.length}>{length=><span>{offset+1}–{offset+length()}</span>}</Show>
        <button disabled={!rows().more} onClick={()=>move(1)}>{t("次へ")}</button>
      </div></Show>
      <div class="project-meetings">
        <For each={rows().items} keyed={row=>row.id} fallback={!props.menu && <p role="status" class="notice">
          {t(offset ? "このページに会議はありません。" : day!==undefined ? "この日の会議はありません。" : "まだ会議はありません。")}
        </p>}>{row=>
          <button class={props.menu ? "row":"row recent-meeting"} aria-current={props.current ? props.current===row().id ? "true":"false" : undefined}
            aria-description={row().title} onClick={()=>props.open(row().id)}>
            {props.menu ? <FileText/> : <CalendarDays/>}<bdi class="truncate">{row().title}</bdi>
            {!props.menu && <><time>{day===undefined ? date(row().date) : clock(row().date)}</time><ChevronRight/></>}
          </button>}
        </For>
      </div>
    </>}</Show>
  </>;
}
