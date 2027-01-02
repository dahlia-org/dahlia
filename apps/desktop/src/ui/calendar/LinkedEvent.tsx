import { ArrowUpRight, ChevronDown, ChevronRight, Users, Video } from "@lucide/solid";
import { createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import type { Client } from "../../contract/api";
import { canJoinAndRecord, sameOccurrence, type AgendaItem, type ConferenceTarget, type LinkedEventInfo, type Occurrence } from "../../contract/calendar";
import type { CalendarAttendee } from "../../contract/calendar-attendees";
import type { JoinPlan } from "../../contract/recording-preferences";
import { createLanguage, createRequestError, createTranslator } from "../language";
import { date } from "../time";
import { latestRequest } from "../workspace-changes";
import { EventBody } from "./EventBody";
import { EventStatus, supportsReply, type Agenda } from "./Agenda";
import { eventTime } from "./event-time";
import "./attendees.css";

type Props={
  api:Pick<Client,"respondEvent"|"eventPreview"|"autoRecord"|"unlinkEvent"|"linkedAttendees"|"openEvent"|"joinEvent"|"openCalendarPage">;
  id:string;linked:LinkedEventInfo|Occurrence;agenda:Agenda;trashed:boolean;blocked:boolean;busy:boolean;
  plan?:JoinPlan;join:(target:ConferenceTarget,plan:JoinPlan)=>void;
};

function Invitees(props:Pick<Props,"api"|"id"|"linked">) {
  const t=createTranslator();
  const [people,show]=createSignal<CalendarAttendee[]>();
  const [error,fail]=createRequestError();
  const [query,search]=createSignal("");
  const [limit,more]=createSignal(20);
  const request=latestRequest();
  onCleanup(request.cancel);
  function load() {
    const {event,start}=props.linked;
    void request.run(()=>props.api.linkedAttendees({id:props.id,event,start}),show,fail);
  }
  untrack(load);
  const results=createMemo(()=>{
    const needle=query().trim().normalize("NFKC").toLowerCase();
    return (people() ?? []).filter(person=>person.email.includes(needle) || person.displayName?.normalize("NFKC").toLowerCase().includes(needle));
  });
  return <Show when={people()} fallback={error() ?
    <div class="actions" role="alert">{error()}<button onClick={()=>{fail("");load();}}>{t("再試行")}</button></div> :
    <small role="status">{t("読み込み中…")}</small>}>
    <div class="invitee-list">
      <small>{t("紐付けた時点の招待先です。実際の出席状況とは異なります。")}</small>
      <Show when={people()!.length>6}><input type="search" value={query()} aria-label={t("名前やメールアドレスで絞り込む")}
        placeholder={t("名前やメールアドレスで絞り込む")} onInput={event=>{search(event.currentTarget.value);more(20);}}/></Show>
      {!results().length && <p role="status">{t("該当する招待者はいません。")}</p>}
      <ul><For each={results().slice(0,limit())}>{person=><li>
        {person.displayName && <bdi>{person.displayName}</bdi>}<bdi dir="ltr">{person.email}</bdi>
      </li>}</For></ul>
      <Show when={results().length>limit()}><button onClick={()=>more(limit()+20)}>{t("さらに表示（残り{0}人）",results().length-limit())}</button></Show>
    </div>
  </Show>;
}

function createEventActions(props:Pick<Props,"agenda"|"busy">) {
  const {agenda}=props;
  const [working,lock]=createSignal(false);
  const [failure,fail]=createRequestError();
  const busy=()=>working() || props.busy || agenda.replying();
  let pending=false;
  async function run(action:()=>Promise<void>,refresh=true) {
    if (pending || busy()) return;
    pending=true;lock(true);fail("");
    try {await action();}
    catch (reason) {fail(reason);}
    finally {
      if (refresh) await agenda.reload();
      pending=false;lock(false);
    }
  }
  return {busy,run,failure};
}

export function LinkedEvent(props:Props) {
  const {api,agenda}=props;
  const t=createTranslator(),language=createLanguage();
  const saved=()=>{const linked=props.linked;return "title" in linked ? linked : undefined;};
  const item=createMemo(()=>props.plan && agenda.page()?.events.find(entry=>sameOccurrence(entry,props.linked)));
  const time=()=>{language();return date(props.linked.start);};
  const [expanded,expand]=createSignal(false);
  const actions=createEventActions(props);
  const {busy,run,failure}=actions;
  return <div class="linked-event">
    <Show when={item()} fallback={<><time>{time()}</time><strong>{saved()?.title}</strong></>}>{entry=>
      <EventDetails api={api} item={entry()} id={saved() ? props.id : undefined} agenda={agenda} plan={props.plan}
        blocked={props.blocked} busy={props.busy} actions={actions} trashed={props.trashed} join={props.join}/>}
    </Show>
    <Show when={props.plan && !item() && (!saved() || saved()!.end>Date.now()) && (agenda.failed() || agenda.page())}>
      <div class="actions"><small role="status">{t(agenda.failed() ? "予定を取得できません。カレンダーの選択と接続を確認してください。" : "予定が見つかりません。カレンダーを確認してください。")}</small>
        <button disabled={agenda.refreshing()} onClick={()=>agenda.reload(true)}>{t("予定を更新")}</button>
      </div>
    </Show>
    <Show when={failure()}><p role="alert">{failure()}</p></Show>
    <Show when={!!saved()?.invited}><div class="linked-attendees">
      <button aria-expanded={expanded() ? "true":"false"} onClick={()=>expand(!expanded())}>
        <Users/>{t("予定の招待者（{0}人）",saved()!.invited!)}<ChevronRight/>
      </button>
      <Show when={expanded()}><Invitees api={api} id={props.id} linked={props.linked}/></Show>
    </div></Show>
    <Show when={saved() && !props.trashed}><div class="actions">
      <button class="quiet" disabled={busy()} onClick={()=>void run(()=>api.unlinkEvent({id:props.id}))}>{t("予定との紐付けを解除")}</button>
    </div></Show>
  </div>;
}

type Details=Pick<Props,"api"|"agenda"|"plan"|"busy"|"blocked"|"join"> & {
  item:AgendaItem;id?:string;trashed?:boolean;open?:()=>void;actions?:ReturnType<typeof createEventActions>;
};

export function EventDetails(props:Details) {
  const {api,agenda}=props;
  const t=createTranslator(),language=createLanguage();
  const {busy,run,failure}=untrack(()=>props.actions) ?? createEventActions(props);
  const time=()=>{language();return eventTime(props.item);};
  const invitation=()=>!props.trashed && props.item.participation==="invitee";
  const canReply=()=>!props.trashed && supportsReply(props.item);
  function join() {
    const current=props.item,plan=props.plan;
    if (busy() || !current?.host || !plan) return;
    const {event,start,host}=current;
    const target={event,start,host};
    if (!props.blocked && canJoinAndRecord(current)) props.join(target,plan);
    else void run(()=>props.id ? api.openEvent({id:props.id,target}) : api.joinEvent(target));
  }
  const recording=()=>!props.blocked && canJoinAndRecord(props.item);
  const sharing=()=>props.plan?.capture!=="off" || props.plan.liveCanvas || props.plan.analyzeCaptures;
  return <>
    <time>{time()}<EventStatus item={props.item} mode="detail">
      <Show when={canReply()}>
        <ChevronDown aria-hidden="true"/>
        <select aria-label={t("出欠を回答")} disabled={busy() || agenda.refreshing()}
          aria-description={t("主催者に出欠の返信を送ります。")} value={props.item.response ?? ""}
          onChange={event=>{
            const response=event.currentTarget.value;
            event.currentTarget.value=props.item.response ?? "";
            if (response==="accepted" || response==="tentative" || response==="declined")
              void run(()=>agenda.respond(api,props.item,response),false);
          }}>
          <option value="accepted" disabled={props.item.response==="accepted"}>{t("承諾")}</option>
          <option value="tentative" disabled={props.item.response==="tentative"}>{t("仮承諾")}</option>
          <option value="declined" disabled={props.item.response==="declined"}>{t("辞退")}</option>
        </select>
      </Show>
    </EventStatus></time>
    {props.open ? <h2>{props.item.title}</h2> : <strong>{props.item.title}</strong>}
    <Show when={props.item.hasCalendarPage}><button class="quiet calendar-page" disabled={busy()} onClick={()=>void run(()=>{
      const {event,start}=props.item;return api.openCalendarPage({event,start});
    })}>{t(props.item.provider==="google" ? (invitation() ? "Google カレンダーで回答" : "Google カレンダーで開く")
      : invitation() && !canReply() ? "カレンダーで回答" : "カレンダーで開く")}<ArrowUpRight/></button></Show>
    <Show when={!props.trashed}>
      <div class="event-actions">
        {props.open && <button disabled={busy()} onClick={()=>props.open?.()}>{t("会議を開く")}</button>}
        <Show when={props.item.host}><button class="join" disabled={busy()} aria-description={props.item.host} onClick={join}>
          <Video/><bdi>{t(!recording() ? "参加のみ" : sharing() ? "会議に参加・録音" : "会議に参加（録音のみ）")}
            <Show when={recording() && sharing()}><small>
              {t(props.plan?.capture==="window" ? "会議ウィンドウのみ自動撮影" : props.plan?.capture==="display" ? "主画面全体を自動撮影" : "自動撮影なし")}
              {" · "}{t(props.plan?.liveCanvas ? "発話と撮影画像をライブ Canvas に送信" : "ライブ Canvas への送信なし")}
              {props.plan?.analyzeCaptures && <> · {t("撮影画像を AI に送信")}</>}
            </small></Show>
          </bdi>
        </button></Show>
        <Show when={!props.item.allDay && (props.item.autoRecord || props.item.start>Date.now())}>
          <label class="event-reservation">{t("今回のみ自動録音")}
            <input type="checkbox" role="switch" disabled={busy()} checked={props.item.autoRecord}
              aria-description={t("アプリ起動中に予定の開始時刻から録音します。")} onChange={change=>{
                const {event,start,autoRecord}=props.item;
                change.currentTarget.checked=autoRecord;
                void run(()=>api.autoRecord({event,start,enabled:!autoRecord}));
              }}/>
          </label>
        </Show>
      </div>
    </Show>
    <Show when={!props.actions && failure()}><p role="alert">{failure()}</p></Show>
    <EventBody api={api} item={props.item}/>
  </>;
}
