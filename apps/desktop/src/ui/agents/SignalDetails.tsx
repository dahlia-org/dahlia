import type { AgentInboxPage, InboxSignal } from "../../contract/inbox-items";
import { language, translate } from "../language";
import { RelatedTasks } from "./RelatedTasks";

const labels={reminder:"リマインダー",incoming:"取り込み・予定の結果",reply:"受信箱への回答",
  "meeting.started":"録音開始時（合図のみ）","meeting.ended":"録音終了時（合図のみ）"} as const;

export function received(at:number) {
  return new Date(at).toLocaleString(language(),{dateStyle:"medium",timeStyle:"short"});
}

export function SignalDetails({events,related}:{events:InboxSignal[];related?:AgentInboxPage["related"]}) {
  return <>{events.map(event=><div key={event.id} className="review-signal">
    <small>{translate(labels[event.kind])} · {received(event.at)}</small>
    <pre dir="auto">{event.note}</pre>
    {(event.kind==="meeting.started" || event.kind==="meeting.ended") && <>
      <small>{translate("録音開始：{0}",received(event.started))} · {event.to===null ? translate("{0}秒から",event.from) : translate("{0}〜{1}秒",event.from,event.to)}</small>
      {event.transcriptTimeout && <small>{translate("録音終了から24時間以内に文字起こしが完了しませんでした。")}</small>}
      <pre dir="auto">{event.instructions}</pre>
    </>}
    {event.kind==="reply" && <pre dir="auto">{event.itemKind==="suggestion" ? translate("採用済み") : event.answer ?? translate("回答せずに見送り")}</pre>}
    {event.kind==="incoming" && <>{event.topic && <pre dir="auto">{event.topic}</pre>}{event.reference && <pre dir="auto">{event.reference}</pre>}</>}
    <RelatedTasks items={related?.[event.id]}/>
  </div>)}</>;
}
