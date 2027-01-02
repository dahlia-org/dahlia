import { CalendarDays } from "@lucide/solid";
import type { CalendarEditReview, CalendarFields } from "../../contract/calendar-review";
import { translate, type Message } from "../language-core";
import { EventFields, EventLine } from "./CalendarReview";

function period({start,end,allDay}:CalendarFields,format:Intl.DateTimeFormat,days:Intl.DateTimeFormat) {
  if (start===undefined || end===undefined) return;
  if (allDay) return `${translate("終日")} · ${days.formatRange(start,end-1)}`;
  return `${format.format(start)} → ${format.format(end)}`;
}

type Edit=Extract<CalendarEditReview,{action:"create"|"update"}>;
function EditedFields({review,format,days}:{review:Edit;format:Intl.DateTimeFormat;days:Intl.DateTimeFormat}) {
  const {fields}=review;
  const current=review.action==="update" ? review.current : undefined;
  const datesChanged=fields.allDay!==undefined || fields.start!==undefined || fields.end!==undefined;
  const rows:[Message,string|undefined,string|undefined][]=[
    ["件名",current?.title,fields.title],
    ["日時",current && period(current,format,days),datesChanged ? period({start:fields.start ?? current?.start,
      end:fields.end ?? current?.end,allDay:fields.allDay ?? current?.allDay},format,days) : undefined],
    ["場所",current?.location,fields.location],
    ["予定の説明",current?.description,fields.description],
  ];
  return <dl class="calendar-changes">{rows.map(([label,before,after])=>after!==undefined && <div>
    <dt>{translate(label)}</dt>
    {current && <dd class="previous"><span>{translate("変更前")}</span><bdi>{before || translate("未設定")}</bdi></dd>}
    <dd>{current && <span>{translate("変更後")}</span>}<bdi>{after || translate(current ? "この項目を消去" : "未設定")}</bdi></dd>
  </div>)}</dl>;
}

export function CalendarEditDetails({review,locale}:{review:CalendarEditReview;locale:string}) {
  const format=new Intl.DateTimeFormat(locale,{year:"numeric",month:"short",day:"numeric",hour:"numeric",minute:"2-digit",timeZoneName:"shortOffset"});
  const days=new Intl.DateTimeFormat(locale,{dateStyle:"medium"});
  return <div class="calendar-preview calendar-edit">
    <div class="calendar-route"><CalendarDays aria-hidden="true"/><bdi>{review.title}</bdi>{review.account && <bdi>{review.account}</bdi>}</div>
    {review.action!=="create" && <>
      {review.recurring && <p class="calendar-occurrence">{translate("繰り返しのうち、この回だけが対象です。")}</p>}
      <EventLine event={review.current} format={format} days={days} editing/>
    </>}
    {review.action==="create" || review.action==="update" ? <EditedFields review={review} format={format} days={days}/> : <EventFields event={review.current}/>}
    <small>{translate("Mac の現地時刻：{0}",format.resolvedOptions().timeZone)}</small>
    {review.action!=="create" && <p class="calendar-impact">{translate(review.action==="respond" ? "主催者に出欠の返信を送ります。" : "主催者や参加者に通知される場合があります。")}</p>}
    <small>{translate("この操作でモデルに返すのは、操作の種類と成否だけです。")}</small>
  </div>;
}
