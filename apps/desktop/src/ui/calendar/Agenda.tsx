import { ArrowUpRight, CalendarClock, DoorOpen, MapPin, CalendarDays, ChevronDown, ChevronRight, CircleCheck, CircleDashed, CircleHelp, CircleX, Clock3, RefreshCw, UserRound, Video } from "@lucide/solid";
import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import type { Client } from "../../contract/api";
import type { AgendaItem, Occurrence, InvitationResponse } from "../../contract/calendar";
import { includesCalendar, type CalendarProvider, type CalendarSource } from "../../contract/calendar-selection";
import { createEventPreview } from "./EventBody";
import { meetingLinkService } from "../../contract/meeting-links";
import { createLanguage, createRequestError, createTranslator } from "../language";
import { requestSetting } from "../setting-request";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { calendarName, incompleteCalendar } from "./coverage";
import { eventDuration, eventTime, occurrenceKey } from "./event-time";
import { scheduleDay } from "./schedule-day";

export function createAgenda(api:Pick<Client,"upcoming">,changes:EventTarget,enabled:()=>boolean) {
  const [page,show]=createSignal<Awaited<ReturnType<Client["upcoming"]>>>();
  const [failed,fail]=createSignal(false);
  const [refreshing,busy]=createSignal(false);
  const request=latestRequest();
  const [replying,sending]=createSignal(false);
  let watching=false,responding=false,forcing=false;
  async function respond(client:Pick<Client,"respondEvent">,item:AgendaItem,response:InvitationResponse) {
    if (responding || forcing || !watching || !page()?.events.includes(item) || !supportsReply(item) || item.response===response) return;
    const {event,start,title,end,response:expected}=item;
    responding=true;sending(true);
    try {await client.respondEvent({event,start,title,end,expected,response});}
    finally {
      await reload(true);
      responding=false;sending(false);
    }
  }
  function reload(refresh=false) {
    if (!watching || forcing && !refresh) return;
    if (refresh) {forcing=true;busy(true);}
    return request.run(()=>api.upcoming({refresh}),value=>{
      show(value);fail(false);forcing=false;busy(false);
    },()=>{show(undefined);fail(true);forcing=false;busy(false);});
  }
  function clear() {
    request.cancel();show(undefined);fail(false);forcing=false;busy(false);
  }
  createEffect(enabled,active=>{
    clear();
    if (!active) return;
    watching=true;
    const load=()=>{if (!document.hidden) reload();};
    load();
    const timer=setInterval(load,30_000);
    window.addEventListener("focus",load);
    document.addEventListener("visibilitychange",load);
    const stop=observeWorkspace(changes,event=>{
      if (event.kind==="calendar" || (event.kind==="preferences" && !event.agendaUnchanged)) {clear();load();}
      if (event.kind==="recordings") load();
    });
    return ()=>{
      watching=false;stop();request.cancel();clearInterval(timer);
      window.removeEventListener("focus",load);
      document.removeEventListener("visibilitychange",load);
    };
  });
  return {page,failed,refreshing,reload,replying,respond,settings:()=>requestSetting(changes,{page:"calendar"})};
}

export type Agenda=ReturnType<typeof createAgenda>;

const statuses={
  accepted:[CircleCheck,"参加予定"], tentative:[Clock3,"仮承諾"], declined:[CircleX,"辞退"],
  unconfirmed:[CircleDashed,"未回答"], unknown:[CircleHelp,"回答不明"],
  organizer:[UserRound,"主催"], personal:[CalendarDays,"招待なし"],
} as const;

export function supportsReply(item:AgendaItem) {
  return item.participation==="invitee" && item.provider==="mac" && item.canRespond;
}

export function EventStatus(props:{item:AgendaItem;mode:"dot"|"icon"|"detail";children?:import("@solidjs/web").JSX.Element}) {
  const t=createTranslator();
  const status=createMemo(()=>{
    const {participation,response}=props.item;
    return participation && participation!=="invitee" ? participation : response ?? "unknown";
  });
  return <>
    <Show when={status()} keyed>{value=>{
      const [Icon,label]=statuses[value];
      return <span class={props.mode==="dot" ? "event-dot" : "event-status"} data-response={value}
        role={props.mode==="detail" ? undefined : "img"} aria-label={props.mode==="detail" ? undefined : t(label)}>
        {props.mode!=="dot" && <Icon aria-hidden="true"/>}
        {props.mode==="detail" && t(label)}
        {props.children}
      </span>;
    }}</Show>
    {props.mode==="detail" && (props.item.away || !props.item.allDay && props.item.start<=Date.now()) &&
      <span>{t(props.item.away ? "不在" : "進行中")}</span>}
  </>;
}

function EventRow(props:{item:AgendaItem;open:(slot:Occurrence)=>void}) {
  const t=createTranslator(),language=createLanguage();
  const time=()=>{language();return eventTime(props.item);};
  const service=()=>props.item.host && (meetingLinkService(props.item.host)?.name ?? props.item.host);
  return <button class="agenda-item" onClick={()=>props.open({event:props.item.event,start:props.item.start})}>
    <span class="agenda-caption"><time>{time()}
      <EventStatus item={props.item} mode="icon"/>
    </time><strong>{props.item.title}</strong></span>
    {props.item.autoRecord && <Clock3 class="reserved" aria-label={t("録音予約済み")}/>}
    <Show when={service()}><span class="agenda-service"><Video aria-label={t("通話リンクあり")}/><bdi>{service()}</bdi></span></Show>
    <ChevronRight/>
  </button>;
}

type Props={compact?:boolean;api:Pick<Client,"openCalendarSource"|"eventPreview"|"joinEvent">;agenda:Agenda;source:CalendarSource;closePicker?:()=>void;schedule?:()=>void;open:(slot:Occurrence)=>void};

export function Upcoming(props:Props) {
  const {agenda,api}=props;
  const t=createTranslator(),language=createLanguage();
  const [expanded,expand]=createSignal(true);
  const [limit,setLimit]=createSignal(untrack(()=>props.closePicker) ? 20 : 3);
  const week=()=>!!props.compact || limit()>3;
  const [opening,busy]=createSignal(false);
  const [error,fail]=createRequestError();
  const request=latestRequest();
  onCleanup(request.cancel);
  function open(provider:CalendarProvider) {
    busy(true);fail("");
    void request.run(()=>api.openCalendarSource({provider}),()=>busy(false),reason=>{busy(false);fail(reason);});
  }
  const name=(provider:CalendarProvider)=>{language();return calendarName(provider);};
  const heading=()=>t(week() ? "今後の予定" : "今日の予定");
  const warning=()=>{
    language();
    const missing=agenda.page()?.missing;
    return missing?.length ? incompleteCalendar(missing) : "";
  };
  const events=createMemo(()=>{
    const page=agenda.page();
    return page && (week() ? page.events : scheduleDay(Date.now(),page.events).items);
  });
  const shown=createMemo(()=>events()?.slice(0,limit()));
  return <div class="agenda" aria-label={heading()}>
    <div class="agenda-heading">
      <button aria-expanded={expanded() ? "true":"false"} onClick={()=>expand(!expanded())}>
        <CalendarDays/>{heading()}{!!events()?.length && <span>{events()?.length}</span>}{expanded() ? <ChevronDown/> : <ChevronRight/>}
      </button>
      <Show when={!props.compact}><div class="agenda-sources">{(["mac","google"] as const).map(provider=>
        <Show when={includesCalendar(props.source,provider)}>
          <button aria-label={t("{0} を開く",name(provider))} disabled={opening()} onClick={()=>open(provider)}>{name(provider)}<ArrowUpRight/></button>
        </Show>)}
      </div></Show>
      <Show when={expanded()}><button class="icon" aria-label={t("予定を更新")} disabled={agenda.refreshing()}
        aria-busy={agenda.refreshing() ? "true":"false"} onClick={()=>{fail("");agenda.reload(true);}}><RefreshCw/></button></Show>
    </div>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <Show when={expanded()}><div class="agenda-list">
      <Show when={agenda.failed() || warning()} fallback={!events()?.length &&
        <p>{t(!events() ? "読み込み中…" : week() ? "今後7日間に表示する予定はありません" : "今日これからの予定はありません")}</p>}>
        <div class="agenda-warning">
          {agenda.failed() ? <p role="alert">{t("予定を取得できません。カレンダーの選択と接続を確認してください。")}</p> :
            <p role="status" class="calendar-incomplete">{warning()}</p>}
          <button class="quiet" onClick={()=>{props.closePicker?.();void agenda.settings();}}>{t("カレンダー設定を開く")}</button>
        </div>
      </Show>
      <For each={shown()} keyed={occurrenceKey}>{row=>
        <Show when={props.compact} fallback={<EventRow item={row()} open={props.open}/>}>
          <CompactEvent api={api} item={row()} open={props.open}/>
        </Show>}
      </For>
      <Show when={agenda.page()}><div class="agenda-more">
        <Show when={!props.closePicker && !props.compact}><button onClick={()=>setLimit(week() ? 3 : 20)}>{t(week() ? "今日の予定" : "今後の予定")}</button></Show>
        <Show when={props.schedule}><button onClick={()=>props.schedule?.()}>
          {props.compact && (events()?.length ?? 0)>limit() ? t("ほかの予定を表示（残り{0}件）",events()!.length-limit()) : t("スケジュールを表示")}
        </button></Show>
        <Show when={!props.compact && week() && (events()?.length ?? 0)>limit()}>
          <button onClick={()=>setLimit(limit()+20)}>{t("ほかの予定を表示（残り{0}件）",(events()?.length ?? 0)-limit())}</button>
        </Show>
      </div></Show>
    </div></Show>
  </div>;
}

type CompactProps={item:AgendaItem;api:Props["api"];open:Props["open"]};

function CompactEvent(props:CompactProps) {
  const t=createTranslator(),language=createLanguage();
  const id=crypto.randomUUID();
  const [visible,show]=createSignal(false);
  const [joining,busy]=createSignal(false);
  const [error,fail]=createRequestError();
  let anchor!:HTMLDivElement,timer:ReturnType<typeof setTimeout>;
  function dismiss() {clearTimeout(timer);show(false);}
  function schedule() {
    clearTimeout(timer);
    timer=setTimeout(()=>{if (anchor.isConnected && !document.querySelector("dialog[open]")) show(true);},450);
  }
  onCleanup(()=>clearTimeout(timer));
  async function join() {
    const {event,start,host}=props.item;
    if (!host || joining()) return;
    busy(true);fail("");
    try {await props.api.joinEvent({event,start,host});}
    catch (reason) {fail(reason);}
    finally {busy(false);}
  }
  return <div class="agenda-row" ref={anchor}>
    <button class="agenda-item" aria-describedby={visible() ? id : undefined}
      onPointerEnter={event=>{if (event.pointerType!=="touch") schedule();}} onPointerLeave={dismiss}
      onFocus={event=>{if (event.currentTarget.matches(":focus-visible")) schedule();}} onBlur={dismiss}
      onKeyDown={event=>{if (event.key==="Escape") dismiss();}}
      onClick={()=>{dismiss();props.open({event:props.item.event,start:props.item.start});}}>
      <span class="agenda-caption"><time>{(language(),eventTime(props.item,true))}</time>
        <EventStatus item={props.item} mode="icon"/><strong>{props.item.title}</strong>
      </span>
      {props.item.autoRecord && <Clock3 class="reserved" aria-label={t("録音予約済み")}/>}
    </button>
    <Show when={props.item.host}><button class="agenda-join" disabled={joining()} aria-description={props.item.host} onClick={join}>{t("参加")}</button></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <Show when={visible()}><EventHint api={props.api} id={id} anchor={anchor} item={props.item} dismiss={dismiss}/></Show>
  </div>;
}

function EventHint(props:Omit<CompactProps,"open"> & {id:string;anchor:HTMLElement;dismiss:()=>void}) {
  const t=createTranslator(),language=createLanguage();
  const {preview,error}=createEventPreview(props);
  const {dismiss}=props;
  const service=()=>props.item.host && (meetingLinkService(props.item.host)?.name ?? props.item.host);
  const location=()=>preview()?.location.trim();
  let card!:HTMLDivElement;
  createEffect(()=>true,()=>{
    function place() {
      const row = props.anchor.getBoundingClientRect();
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
    };
  });
  return <div id={props.id} ref={card} popover="manual" role="tooltip" class="event-hint">
    <div><strong dir="auto">{props.item.title}</strong>{!props.item.allDay && <small>{(language(),eventDuration(props.item))}</small>}</div>
    <div><CalendarClock/><time>{(language(),eventTime(props.item))}</time><EventStatus item={props.item} mode="detail"/></div>
    <Show when={service()}><div><Video/><bdi>{service()}</bdi></div></Show>
    <Show when={location() && !/^https?:/i.test(location()!)}><div><MapPin aria-label={t("場所")}/><bdi>{location()}</bdi></div></Show>
    <Show when={preview()?.rooms?.length}><div><DoorOpen aria-label={t("会議室")}/><bdi>{preview()?.rooms?.join(" · ")}</bdi></div></Show>
    <Show when={preview()?.description}><section dir="auto">{preview()?.description}</section></Show>
    <Show when={error()}><small>{t("予定の詳細を取得できませんでした。")}</small></Show>
  </div>;
}
