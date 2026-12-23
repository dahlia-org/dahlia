import { CalendarDays } from "lucide-react";
import type { CalendarEditReview, CalendarFields } from "../../contract/calendar-review";
import { language, translate, type Message } from "../language";
import { EventFields, EventLine } from "./CalendarReview";

const titles={create:"新しい予定を確認",update:"予定の変更を確認",delete:"予定の削除を確認",respond:"出欠の返信を確認"} as const;
const actions={create:"予定を作成",update:"変更を適用",delete:"この予定を削除"} as const;
const replies={accepted:"承諾して返信",declined:"辞退して返信",tentative:"仮承諾して返信"} as const;

export function calendarEditTitle(review:CalendarEditReview) {
  return translate(titles[review.action]);
}

export function calendarEditAction(review:CalendarEditReview) {
  return translate(review.action==="respond" ? replies[review.response] : actions[review.action]);
}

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
  return <dl className="calendar-changes">{rows.map(([label,before,after])=>after!==undefined && <div key={label}>
    <dt>{translate(label)}</dt>
    {current && <dd className="previous"><span>{translate("変更前")}</span><bdi>{before || translate("未設定")}</bdi></dd>}
    <dd>{current && <span>{translate("変更後")}</span>}<bdi>{after || translate(current ? "この項目を消去" : "未設定")}</bdi></dd>
  </div>)}</dl>;
}

export function CalendarEditDetails({review}:{review:CalendarEditReview}) {
  const format=new Intl.DateTimeFormat(language(),{year:"numeric",month:"short",day:"numeric",hour:"numeric",minute:"2-digit",timeZoneName:"shortOffset"});
  const days=new Intl.DateTimeFormat(language(),{dateStyle:"medium"});
  return <div className="calendar-preview calendar-edit">
    <div className="calendar-route"><CalendarDays aria-hidden="true"/><bdi>{review.title}</bdi>{review.account && <bdi>{review.account}</bdi>}</div>
    {review.action!=="create" && <>
      {review.recurring && <p className="calendar-occurrence">{translate("繰り返しのうち、この回だけが対象です。")}</p>}
      <EventLine event={review.current} format={format} days={days} editing/>
    </>}
    {review.action==="create" || review.action==="update" ? <EditedFields review={review} format={format} days={days}/> : <EventFields event={review.current}/>}
    <small>{translate("Mac の現地時刻：{0}",format.resolvedOptions().timeZone)}</small>
    {review.action!=="create" && <p className="calendar-impact">{translate(review.action==="respond" ? "主催者に出欠の返信を送ります。" : "主催者や参加者に通知される場合があります。")}</p>}
    <small>{translate("この操作でモデルに返すのは、操作の種類と成否だけです。")}</small>
  </div>;
}
