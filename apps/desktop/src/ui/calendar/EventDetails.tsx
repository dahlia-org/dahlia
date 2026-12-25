import { EventStatus } from "./EventStatus";
import type { InvitationResponse } from "../../contract/calendar-review";
import { ArrowUpRight, CalendarClock, ChevronDown, ChevronUp, DoorOpen, MapPin, Users, Video, X } from "lucide-react";
import { type ReactNode, useEffect, useLayoutEffect, useRef, useState } from "react";
import { canJoinAndRecord, type AgendaItem, type CalendarRequests } from "../../contract/calendar";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { useAgenda } from "./AgendaProvider";
import { JoinRecording } from "./JoinRecording";
import { useEventPreview } from "./event-preview";
import { eventTime } from "./event-time";

type Props = {
  api: RequestClient<CalendarRequests>;
  item: AgendaItem;
} & ({id:string; close:()=>void; select?:never} | {id?:never; close?:never; select:(id:string)=>void});

export function EventDetails({api, item, id, close, select}: Props) {
  const {event, start} = item;
  const article = useRef<HTMLElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const {reload,openMeeting} = useAgenda();

  useEffect(() => {
    const element = dialog.current;
    if (!element) return;
    element.showModal();
    return () => element.close();
  }, []);

  async function run(action: () => Promise<void>) {
    setError("");
    setBusy(true);
    try { await action(); }
    catch (reason) { setError(requestError(reason)); reload(); }
    finally { setBusy(false); }
  }

  const content = <>
    <div className="event-heading">
      <time><CalendarClock/>{eventTime(item)}<EventStatus item={item} mode="detail"/></time>
      {close && <button className="icon" aria-label={translate("閉じる")} disabled={busy} onClick={close}><X/></button>}
    </div>
    <h2>{item.title}</h2>
    <EventControls api={api} item={item} busy={busy} run={run} reservable={!id}
      opened={meeting=>{ if (article.current) select?.(meeting); }}>
      {close ? <button disabled={busy} onClick={() => run(async () => {
        await api.eventMeeting({id, event, start});
        close();
      })}>{translate("予定を紐付ける")}</button>
        : <button disabled={busy} onClick={()=>openMeeting({event,start})}>{translate("会議を開く")}</button>}
    </EventControls>
    {error && <p role="alert">{error}</p>}
    <EventBody api={api} item={item}/>
  </>;
  if (!close) return <article ref={article} className="event-sheet" aria-label={translate("予定の詳細")}>{content}</article>;
  return <dialog ref={dialog} className="event-sheet" aria-label={translate("予定の詳細")}
    onCancel={event => { event.preventDefault(); if (!busy) close(); }}>{content}</dialog>;
}

export function EventControls({api,item,busy,run,reservable,id,opened,children}:Pick<Props,"api"|"item"> & {
  busy:boolean; run:(action:()=>Promise<void>)=>void; reservable:boolean; id?:string; opened?:(id:string)=>void; children?:ReactNode;
}) {
  const {event,start,autoRecord,host} = item;
  const {reload,blocked}=useAgenda();
  const invitation=item.participation==="invitee" && reservable;
  const canReply=invitation && item.provider==="mac" && item.canRespond;
  return <>
    {canReply && <Reply key={JSON.stringify([event,start,item.response,item.title,item.end])} current={item.response} busy={busy}
      send={response=>run(async()=>{
        try { await api.respondEvent({event,start,title:item.title,end:item.end,expected:item.response,response}); }
        finally { reload(true); }
      })}/>}
    {item.hasCalendarPage && <button className="quiet calendar-page" disabled={busy}
      onClick={()=>run(()=>api.openCalendarPage({event,start}))}>
      {translate(item.provider==="google" ? (invitation ? "Google カレンダーで回答" : "Google カレンダーで開く")
        : invitation && !canReply ? "カレンダーで回答" : "カレンダーで開く")}<ArrowUpRight/>
    </button>}
    <div className="event-actions">
      {children}
      {reservable && !blocked && canJoinAndRecord(item)
        ? <JoinRecording api={api} occurrence={item} host={item.host} id={id} disabled={busy} run={run} opened={opened}/>
        : host && <button className="join" disabled={busy} aria-description={host} onClick={()=>run(()=>{
            const target={event,start,host};
            return id ? api.openEvent({id,target}) : api.joinEvent(target);
          })}><Video/>{translate("参加のみ")}<span>{host}</span></button>}
      {reservable && !item.allDay && (autoRecord || start > Date.now()) && <label className="event-reservation">
        {translate("今回のみ自動録音")}
        <input type="checkbox" role="switch" disabled={busy} checked={autoRecord}
          aria-description={translate("アプリ起動中に予定の開始時刻から録音します。")} onChange={() => run(async () => {
            await api.autoRecord({event, start, enabled:!autoRecord});
            reload();
          })}/>
      </label>}
    </div>
  </>;
}

export function EventBody({api,item}:Pick<Props,"api"|"item">) {
  const {preview,error:previewError}=useEventPreview(api,item);
  return <div className="event-body">
    {!preview && !previewError && <p role="status">{translate("読み込み中…")}</p>}
    {previewError && <p role="alert">{previewError}</p>}
    {preview?.location && <p><MapPin aria-label={translate("場所")}/>{preview.location}</p>}
    {!!preview?.rooms?.length && <p><DoorOpen aria-label={translate("会議室")}/>{preview.rooms.join(" · ")}</p>}
    {preview?.participants && <Participants names={preview.participants}/>}
    {preview?.description && <div className="event-description">{preview.description}</div>}
  </div>;
}

export function Participants({names,icon=true}:{names:string;icon?:boolean}) {
  const list=useRef<HTMLSpanElement>(null);
  const [overflow,setOverflow]=useState(false);
  const [expanded,setExpanded]=useState(false);
  useLayoutEffect(()=>{
    const element=list.current!;
    const measure=()=>{
      const long=element.offsetHeight>parseFloat(getComputedStyle(element).lineHeight)+1;
      setOverflow(long);
      if (!long) setExpanded(false);
    };
    measure();
    const observer=new ResizeObserver(measure);
    observer.observe(element);
    return ()=>observer.disconnect();
  },[names]);
  return <div className="event-people">
    {icon && <Users aria-label={translate("参加者")}/>}
    <div>
      <div className={expanded ? undefined : "people-preview"}><span ref={list}>{names}</span></div>
      {overflow && <button aria-expanded={expanded} onClick={()=>setExpanded(!expanded)}>
        {expanded ? <ChevronUp/> : <ChevronDown/>}
        {translate(expanded ? "参加者を折りたたむ" : "参加者をすべて表示")}
      </button>}
    </div>
  </div>;
}

const replies={accepted:"承諾して返信",tentative:"仮承諾して返信",declined:"辞退して返信"} as const;

function Reply({current,busy,send}:{current:AgendaItem["response"];busy:boolean;send:(value:InvitationResponse)=>void}) {
  const [choice,choose]=useState<InvitationResponse | "">("");
  return <div className="event-reply">
    <select aria-label={translate("出欠を回答")} disabled={busy} value={choice}
      onChange={event=>choose(event.target.value as InvitationResponse | "")}>
      <option value="">{translate("出欠を回答")}</option>
      <option value="accepted" disabled={current==="accepted"}>{translate("承諾")}</option>
      <option value="tentative" disabled={current==="tentative"}>{translate("仮承諾")}</option>
      <option value="declined" disabled={current==="declined"}>{translate("辞退")}</option>
    </select>
    {choice && <>
      <button disabled={busy} onClick={()=>{send(choice); choose("");}}>{translate(replies[choice])}</button>
      <small>{translate("主催者に出欠の返信を送ります。")}</small>
    </>}
  </div>;
}
