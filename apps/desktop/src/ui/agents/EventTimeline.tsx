import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import { Bell, CalendarClock, CalendarDays, CalendarPlus, ChevronDown, History, Inbox, ListChecks, Mail, MessagesSquare, Mic, Play, Square } from "@lucide/solid";
import { isGmail } from "../../contract/gateway";
import type { Client } from "../../contract/api";
import type { AgentEvent, AgentEventKind } from "../../contract/agent-events";
import type { AgentPlace } from "../navigation";
import { language, requestError, translate, type Message } from "../language-core";
import { clock, date } from "../time";
import { Confirm } from "../ConfirmButton";
import { resolveDestination } from "../reasoning";
import { GmailLogo, SlackLogo } from "./intake/IntakeIcon";
import { affectsAgentWork } from "./agent-queries";
import { createWorkspaceQuery } from "../workspace-query";
import { SignalDetails } from "./SignalDetails";
import { taskLabel } from "./task-label";
import { TaskRow } from "./TaskRow";
import "./event-timeline.css";

const sources={
  mail:[Mail,"メール"],slack:[SlackLogo,"Slack"],external:[Inbox,"取り込み"],
  reply:[MessagesSquare,"受信箱への回答"],
  started:[Mic,"録音開始時"],finished:[Square,"録音終了時"],preparation:[CalendarDays,"会議の24時間前"],
  dailyAgenda:[CalendarDays,"今日の残りの予定"],weeklyAgenda:[CalendarDays,"今後7日間の予定"],beforeMeeting:[CalendarClock,"会議の前"],
  calendarStart:[CalendarClock,"予定の開始時"],calendarEnd:[CalendarClock,"予定の終了時"],calendarInvitation:[CalendarPlus,"未回答の招待"],
  timer:[CalendarClock,"定期実行"],run:[Play,"今すぐ実行"],weeklyReview:[CalendarDays,"週次の振り返り"],
  rollingReview:[ListChecks,"継続リストを更新"],reminder:[Bell,"一度だけ"],
} as const satisfies Record<AgentEventKind,readonly [typeof Bell | typeof SlackLogo,Message]>;

function days(events:AgentEvent[]) {
  const groups=new Map<string,AgentEvent[]>();
  const format=new Intl.DateTimeFormat(language(),{dateStyle:"full"});
  for (const event of events) {
    const day=format.format(event.received);
    const group=groups.get(day);
    if (group) group.push(event);
    else groups.set(day,[event]);
  }
  return [...groups];
}

type Row=Parameters<typeof TaskRow>[0];
type Props={
  api:Row["api"] & Pick<Client,"agentEvents"|"agentSignal"|"closeAgentSignal"|"inbox"|"models">;
  changes:EventTarget;agent:NonNullable<Row["agent"]>;visit:(place:AgentPlace)=>void;openAgent:Row["openAgent"];
  settings:()=>void;
};

function watchTimelineQuery<T>(props:Props,read:()=>Promise<T>) {
  const query=createWorkspaceQuery(props.changes,read,event=>affectsAgentWork(event,props.agent.id) ||
    event.kind==="preferences" || event.kind==="recordings" || event.kind==="recordingStatus");
  query.watch();
  return query;
}

function EventTask(props:Props & {id:string}) {
  const {api,changes}=props;
  const page=watchTimelineQuery(props,()=>api.inbox({agent:props.agent.id,task:props.id}));
  const catalog=createWorkspaceQuery(changes,()=>api.models({}),event=>event.kind==="preferences");
  catalog.watch(createMemo(()=>!!page.data()?.tasks.some(task=>
    [task.executionModel,task.retryDestination,...task.queued ?? []].some(model=>model && !resolveDestination(model)))));
  return <>
    {catalog.error() && <p role="alert">{catalog.error()} <button onClick={catalog.refresh}>{translate("再試行")}</button></p>}
    <Show when={!page.error()} fallback={<p role="alert">{page.error()} <button onClick={page.refresh}>{translate("再試行")}</button></p>}>
      <For each={page.data()?.tasks ?? []} keyed={task=>task.id+":"+task.revision}
        fallback={<p role="status">{translate(page.data() ? "関連するタスクはありません。" : "読み込み中…")}</p>}>
        {task=><TaskRow task={task()} api={api} visit={props.visit} openAgent={props.openAgent} agent={props.agent}
          catalog={catalog.loading() || catalog.error() ? undefined : catalog.data()}/>}
      </For>
    </Show>
  </>;
}

function PendingSignal(props:Props & {id:string}) {
  const {api,id}=props;
  const page=watchTimelineQuery(props,()=>api.agentSignal({agent:props.agent.id,id}));
  const [failure,fail]=createSignal("");
  const [busy,start]=createSignal(false);
  let pending=false;
  return <Show when={page.data()} keyed fallback={page.error() ?
    <p role="alert">{page.error()} <button onClick={page.refresh}>{translate("再試行")}</button></p> :
    <p role="status">{translate("読み込み中…")}</p>}>{snapshot=>{
    const {event,related}=snapshot;
    async function close() {
      if (pending || snapshot!==page.data()) return;
      pending=true;start(true);fail("");
      try {await api.closeAgentSignal({agent:props.agent.id,event});}
      catch (reason) {fail(requestError(reason));}
      finally {pending=false;start(false);}
    }
    return <>
      <SignalDetails events={[event]} related={related && {[event.id]:related}}
        open={thread=>props.visit({page:"ai",agent:props.agent.id,thread})}/>
      <Confirm label={translate("対応済みにする")} message={translate("この合図を Bot の未対応一覧から外します。関連するタスクや受信箱の項目は変わりません。")}
        disabled={busy() || !!page.error()} run={()=>void close()}/>
      {failure() && <p role="alert">{failure()}</p>}
      {page.error() && <p role="alert">{page.error()} <button onClick={page.refresh}>{translate("再試行")}</button></p>}
    </>;
  }}</Show>;
}

function status(event:AgentEvent) {
  return event.handled!=null ? translate("対応済み") : event.transcriptDeadline ? translate("文字起こし待ち") : event.pendingSignal ? translate("確認待ち")
    : event.status && event.notice ? taskLabel({...event,status:event.status,notice:event.notice}) : translate("報告なし");
}

export function EventTimeline(props:Props) {
  const [expanded,expand]=createSignal<string>();
  const [before,select]=createSignal<string>();
  const page=watchTimelineQuery(props,()=>props.api.agentEvents({agent:props.agent.id,filter:"all",before:before()}));
  const groups=createMemo(()=>days(page.data()?.events ?? []));
  const deadline=()=>Math.min(...(page.data()?.events ?? []).map(event=>event.transcriptDeadline ?? Infinity));
  createEffect(deadline,time=>{
    if (!Number.isFinite(time)) return;
    const timer=setTimeout(page.refresh,Math.max(0,time-Date.now())+50);
    return ()=>clearTimeout(timer);
  });
  function move(cursor?:string) {
    expand(undefined);select(cursor);page.refresh();
  }
  return <section class="details agent-tasks event-timeline">
    <div class="agent-task-toolbar"><small>{translate("未対応と直近30日間の履歴")}</small></div>
    <Show when={!page.error()} fallback={<p role="alert">{page.error()} <button onClick={page.refresh}>{translate("再試行")}</button></p>}>
      <For each={groups()} keyed={group=>group[0]} fallback={!page.data() ? <p role="status">{translate("読み込み中…")}</p>
        : <div class="empty"><History/><b>{translate("イベントはありません")}</b>
            {!before() && <><p>{translate("オートメーションで受け付けたイベントがここに並びます。")}</p>
            <button onClick={props.settings}>{translate("自動実行を設定")}</button></>}
          </div>}>{group=>
        <section class="event-day"><h3>{group()[0]}</h3><ol>
          <For each={group()[1]} keyed={item=>item.id}>{row=>{
            const {id,kind,mailService}=untrack(row);
            const [DefaultIcon,label]=sources[kind];
            const Icon=isGmail(mailService ?? "") ? GmailLogo : DefaultIcon;
            const open=()=>expanded()===id;
            const content=<>
              <time datetime={new Date(row().received).toISOString()} aria-description={date(row().received)}>{clock(row().received)}</time>
              <span class="event-marker"><Icon aria-hidden="true"/></span>
              <span class="event-copy"><span>{translate(label)}</span>{row().title && <bdi>{row().title}</bdi>}</span>
              <span class="task-badge" data-status={row().status}>{status(row())}</span>
            </>;
            return <li class="event-entry" data-incoming={["mail","slack","external"].includes(row().kind)}>
              <Show when={!!row().status || !!row().pendingSignal} fallback={<div class="event-line">{content}</div>}>
                <button class="event-line" aria-expanded={open() ? "true":"false"} onClick={()=>expand(open() ? undefined : id)}>{content}<ChevronDown/></button>
              </Show>
              <Show when={open() && row().pendingSignal}>
                <div class="event-detail">
                  {row().transcriptDeadline && <small>{translate("文字起こしを待つ期限：{0}",date(row().transcriptDeadline!))}</small>}
                  <Show when={row().transcriptDeadline ?? "ready"} keyed>{_=><PendingSignal {...props} id={id}/>}</Show>
                </div>
              </Show>
              {open() && row().status && <div class="event-detail"><EventTask {...props} id={id}/></div>}
            </li>;
          }}</For>
        </ol></section>}
      </For>
    </Show>
    {(before() || page.data()?.next) && <div class="actions">
      {before() && <button onClick={()=>move()}>{translate("最新のイベント")}</button>}
      {page.data()?.next && <button onClick={()=>move(page.data()?.next)}>{translate("以前のイベント")}</button>}
    </div>}
  </section>;
}
