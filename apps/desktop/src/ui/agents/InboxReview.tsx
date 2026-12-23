import type { InboxReview } from "../../contract/inbox-items";
import { translate } from "../language";
import { received, SignalDetails } from "./SignalDetails";
import { noticeLabel } from "./task-label";
import { WorkerLine } from "./WorkerActivity";

export function inboxTitle(review:InboxReview) {
  if (review.action==="create") return translate("受信箱に追加");
  return translate(review.action==="read" ? "受信箱の内容をモデルに共有" : "イベントを閉じる");
}

export function InboxDetails({review}:{review:InboxReview}) {
  if (review.action==="create") {
    const {draft,related,meeting}=review;
    return <>
      <small>{noticeLabel(draft.kind)}</small><strong dir="auto">{draft.title}</strong>
      {draft.body && <pre dir="auto">{draft.body}</pre>}
      {!!draft.options.length && <ol className="review-choices">{draft.options.map((option,index)=><li key={option}>
        <bdi>{option}</bdi>{draft.recommended===index && <span>{translate("おすすめ")}</span>}
      </li>)}</ol>}
      {related && <WorkerLine item={related}/>}
      {meeting ? meeting.length ? <>
        <strong>{translate("報告と一緒に閉じる合図（{0}件）",meeting.length)}</strong>
        <SignalDetails events={meeting}/>
      </> : <small>{translate("報告済みです。新しい報告は作りません。")}</small>
        : <small>{translate("受信箱に保存します。これだけではタスクを実行しません。")}</small>}
    </>;
  }
  if (review.action==="close") return <>
    <SignalDetails events={review.events}/>
    {review.events.some(event=>event.kind==="reminder") && <small>{translate("表示したリマインダーは取り消されます。")}</small>}
    <small>{translate("イベントを対応済みにします。回答や提案、関連するタスクは変更しません。")}</small>
  </>;
  const {events,tasks,items,next}=review.page;
  if (!events.length && !tasks.length && !items.length) return <p>{translate("共有する項目はありません。")}</p>;
  return <>
    <small>{translate("表示したイベントと、タスク・確認待ちの項目の名前、状態、日時、識別用 ID を共有します。")}</small>
    <SignalDetails events={events} related={review.page.related}/>
    {items.length>0 && <strong>{translate("確認待ち")}</strong>}
    {items.map(item=><div key={item.id} className="review-schedule"><small>{noticeLabel(item.kind)} · {received(item.created)}</small><bdi>{item.title}</bdi></div>)}
    {tasks.length>0 && <strong>{translate("タスク")}</strong>}
    {tasks.map(item=><WorkerLine key={item.id} item={item}/>)}
    {next!==null && <small>{translate("続きは別の確認で共有します。")}</small>}
  </>;
}
