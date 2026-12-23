import { ArrowRight } from "lucide-react";
import type { CalendarDetail, CalendarListing, CalendarReview } from "../../contract/calendar-review";
import { calendarName, incompleteCalendar } from "../calendar/coverage";
import { language, translate, type Message } from "../language";
import "./calendar-review.css";

const responseLabels={accepted:"承諾",declined:"辞退",tentative:"仮承諾",unconfirmed:"未回答",unknown:"回答不明"} as const;
const titles={list:"予定の一覧を共有",get:"予定の詳細を共有",busy:"予定が入っている時間だけを共有"} as const;

export function calendarReviewTitle(review:CalendarReview) {
  return translate(titles[review.action]);
}

export function CalendarRoute({source,destination}:CalendarReview) {
  return <div className="calendar-route">
    <span>{calendarName(source)}</span>
    <ArrowRight aria-hidden="true"/><bdi aria-label={translate("共有先のモデル")}>{destination}</bdi>
  </div>;
}

export function EventFields({event}:{event:CalendarDetail}) {
  const fields:[Message,string|undefined][]=[
    ["場所",event.location],["参加者",event.participants],["通話リンク",event.url],["予定の説明",event.description],
  ];
  return <dl>{fields.map(([label,value])=>value && <div key={label}>
    <dt>{translate(label)}</dt><dd dir="auto">{value}</dd>
  </div>)}</dl>;
}

export function EventLine({event,format,days,showProvider,editing}:{event:CalendarListing;format:Intl.DateTimeFormat;days:Intl.DateTimeFormat;showProvider?:boolean;editing?:boolean}) {
  return <div className="calendar-event">
    <bdi>{event.title || translate("件名なし")}</bdi>
    <span>{translate(responseLabels[event.response])}</span>
    <time>{showProvider && `${calendarName(event.provider)} · `}{event.allDay ? `${translate("終日")} · ${days.formatRange(event.start,event.end-1)}` : format.formatRange(event.start,event.end)}</time>
    {event.shortened && <small>{translate(editing ? "長い項目の一部を省略しています。" : "長い項目は表示した部分だけを共有します。")}</small>}
  </div>;
}

export function CalendarDetails({review}:{review:CalendarReview}) {
  const format=new Intl.DateTimeFormat(language(),{dateStyle:"medium",timeStyle:"short"});
  const days=new Intl.DateTimeFormat(language(),{dateStyle:"medium"});
  if (review.action==="get") return <div className="calendar-preview">
    <EventLine event={review.event} format={format} days={days}/><EventFields event={review.event}/>
    <small>{translate("この予定の照会用 ID も共有します。")}</small>
  </div>;
  const busy=review.action==="busy";
  const count=busy ? review.busy.length : review.events.length;
  return <div className="calendar-preview">
    <div className="calendar-span"><time>{format.formatRange(review.range.from,review.range.to)}</time>
      <strong>{translate(busy ? "{0} 区間" : "予定 {0} 件",count)}</strong></div>
    {!!review.missing.length && <p className="calendar-incomplete" role="status">{incompleteCalendar(review.missing)}</p>}
    <p>{busy ? translate("件名や参加者は送りません。終日・辞退・空きの予定は除きます。")
      : translate("件名・日時・回答と照会用 ID を共有します。参加者・場所・説明は送りません。")}</p>
    {!busy && review.calendars.length>0 && <div className="calendar-directory">
      <p>{translate("次の Mac の予定表名・書き込み可否・既定の指定も共有します。")}</p>
      {review.calendars.map(item=><div key={item.calendarID}>
        <bdi>{item.title}{item.primary && translate("（既定）")}</bdi>
        <span>{translate(item.writable ? "書き込み可能" : "読み取り専用")}</span>
      </div>)}
    </div>}
    {!busy && review.truncated && <small>{translate("最初の100件のみです。残りの予定は共有しません。")}</small>}
    {count>0 && <ol>{busy ? review.busy.map(item=><li key={item.start}><time>{format.formatRange(item.start,item.end)}</time></li>)
      : review.events.map((event,index)=><li key={index}><EventLine event={event} format={format} days={days} showProvider={review.source==="both"}/></li>)}</ol>}
  </div>;
}
