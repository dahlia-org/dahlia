import { useCallback, useState } from "react";
import { Bell, CalendarClock, CalendarDays, CalendarPlus, ChevronDown, History, Inbox, ListChecks, Mail, MessagesSquare, Mic, Play, Square } from "lucide-react";
import { isGmail } from "../../contract/gateway";
import { GmailLogo, SlackLogo } from "./intake/IntakeIcon";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { AgentEvent, AgentEventKind } from "../../contract/agent-events";
import type { AgentPlace } from "../navigation";
import { language, translate, type Message } from "../language";
import { clock, date } from "../time";
import { useAgentEvents, useInbox, useTaskPage } from "./agent-data";
import { ConfirmButton } from "../ConfirmButton";
import { SignalDetails } from "./SignalDetails";
import { RelatedTasks } from "./RelatedTasks";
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

type Props={
  api:Client; changes:EventTarget; agent:Agent;
  place:Extract<AgentPlace,{section:"events"}>; visit:(place:AgentPlace)=>void;
};

function EventTask({api,changes,agent,visit,id}:Props & {id:string}) {
  const {page,error,retry}=useInbox(api,changes,{agent:agent.id,task:id});
  const task=page?.tasks[0];
  if (error) return <p role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></p>;
  if (!task) return <p role="status">{page ? translate("関連するタスクはありません。") : translate("読み込み中…")}</p>;
  return <TaskRow key={task.revision} task={task} agent={agent} visit={visit} api={api}/>;
}

function PendingSignal({api,agent,changes,id,visit}:Props & {id:string}) {
  const load=useCallback(()=>api.agentSignal({agent:agent.id,id}),[api,agent.id,id]);
  const {page,error,retry}=useTaskPage(load,changes,agent.id);
  const [failure,setFailure]=useState("");
  const [busy,setBusy]=useState(false);
  async function close() {
    if (!page || busy) return;
    setBusy(true);
    try { await api.closeAgentSignal({agent:agent.id,event:page.event}); }
    catch (reason) { setFailure(String(reason)); }
    finally { setBusy(false); }
  }
  if (error) return <p role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></p>;
  if (!page) return <p role="status">{translate("読み込み中…")}</p>;
  return <><SignalDetails events={[page.event]}/>
    <RelatedTasks items={page.related} open={thread=>visit({page:"ai",agent:agent.id,thread})}/>
    <ConfirmButton label={translate("対応済みにする")} message={translate("この合図を Bot の未対応一覧から外します。関連するタスクや受信箱の項目は変わりません。")}
      disabled={busy} accept={()=>void close()}/>
    {failure && <p role="alert">{failure}</p>}
  </>;
}

function EventRow({event,expanded,toggle,...props}:Props & {event:AgentEvent;expanded:boolean;toggle:()=>void}) {
  const [DefaultIcon,label]=sources[event.kind];
  const Icon=event.mailService && isGmail(event.mailService) ? GmailLogo : DefaultIcon;
  const status=event.handled!=null ? translate("対応済み") : event.transcriptDeadline ? translate("文字起こし待ち") : event.pendingSignal ? translate("確認待ち")
    : event.status && event.notice ? taskLabel({...event,status:event.status,notice:event.notice}) : translate("報告なし");
  const content=<>
    <time dateTime={new Date(event.received).toISOString()} aria-description={date(event.received)}>{clock(event.received)}</time>
    <span className="event-marker"><Icon aria-hidden="true"/></span>
    <span className="event-copy"><span>{translate(label)}</span>{event.title && <bdi>{event.title}</bdi>}</span>
    <span className="task-badge" data-status={event.status}>{status}</span>
  </>;
  return <li className="event-entry" data-incoming={event.kind==="mail" || event.kind==="slack" || event.kind==="external"}>
    {event.status || event.pendingSignal ? <button className="event-line" aria-expanded={expanded} onClick={toggle}>{content}<ChevronDown aria-hidden="true"/></button>
      : <div className="event-line">{content}</div>}
    {expanded && event.pendingSignal && <div className="event-detail">
      {event.transcriptDeadline && <small>{translate("文字起こしを待つ期限：{0}",date(event.transcriptDeadline))}</small>}
      <PendingSignal key={event.transcriptDeadline ?? "ready"} {...props} id={event.id}/>
    </div>}
    {expanded && event.status && <div className="event-detail"><EventTask {...props} id={event.id}/></div>}
  </li>;
}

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

export function EventTimeline(props:Props & {settings:()=>void}) {
  const {api,changes,agent,place,visit}=props;
  const {before}=place;
  const [expanded,setExpanded]=useState<string>();
  const {page,error,retry}=useAgentEvents(api,changes,{agent:agent.id,filter:"all",before});
  return <section className="details agent-tasks event-timeline">
    <div className="agent-task-toolbar">
      <small>{translate("未対応と直近30日間の履歴")}</small>
    </div>
    {error ? <p role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></p>
      : !page ? <p role="status">{translate("読み込み中…")}</p>
      : !page.events.length ? <div className="empty"><History/><b>{translate("イベントはありません")}</b>
          {!before && <><p>{translate("オートメーションで受け付けたイベントがここに並びます。")}</p>
            <button onClick={props.settings}>{translate("自動実行を設定")}</button></>}
        </div>
      : days(page.events).map(([day,events])=><section className="event-day" key={day}>
          <h3>{day}</h3><ol>{events.map(event=><EventRow key={event.id} {...props} event={event} expanded={event.id===expanded}
            toggle={()=>setExpanded(event.id===expanded ? undefined : event.id)}/>)}</ol>
        </section>)}
    {(before || page?.next) && <div className="actions">
      {before && <button onClick={()=>visit({...place,before:undefined})}>{translate("最新のイベント")}</button>}
      {page?.next && <button onClick={()=>visit({...place,before:page.next})}>{translate("以前のイベント")}</button>}
    </div>}
  </section>;
}
