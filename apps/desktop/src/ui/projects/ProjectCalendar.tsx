import type { ProjectDay } from "../../contract/library";
import { language, translate } from "../language";
import { clock } from "../time";
import { firstWeekday, monthCells } from "./month";

type Props = {
  month: number;
  days: ProjectDay[];
  openDay: (day: number) => void;
  select: (id: string) => void;
};

export function ProjectCalendar({month, days, openDay, select}: Props) {
  const locale = language();
  const weekday = new Intl.DateTimeFormat(locale, {weekday: "short"});
  const full = new Intl.DateTimeFormat(locale, {dateStyle: "full"});
  const cells = monthCells(month, days, firstWeekday(navigator.language));
  const today = new Date().toDateString();
  return <>
    <div className="project-month">
      {cells.slice(0, 7).map(({date}) => <span className="month-weekday" key={date.getDay()}>{weekday.format(date)}</span>)}
      {cells.map(({date, inMonth, entry}) => {
        const label = full.format(date);
        const open = () => openDay(date.getTime());
        const count = entry && translate("{0} の会議をすべて表示（{1} 件）", label, entry.count);
        return <div className="month-cell" key={date.getTime()} data-outside={!inMonth || undefined}
          aria-current={date.toDateString() === today ? "date" : undefined}>
          {entry ? <>
            <button className="day-number" onClick={open} aria-label={count} aria-haspopup="dialog">
              <span>{date.getDate()}</span><small>{entry.count}</small>
            </button>
            {entry.meetings.map(item => <button className="day-meeting" key={item.id} aria-description={`${clock(item.date)} · ${item.title}`}
              aria-label={`${label} ${clock(item.date)} ${item.title}`} onClick={() => select(item.id)}>
              <bdi className="truncate">{item.title}</bdi>
            </button>)}
            {entry.count > entry.meetings.length && <button className="day-more" onClick={open} aria-haspopup="dialog">
              {translate("ほか {0} 件", entry.count - entry.meetings.length)}</button>}
          </> : <span className="day-number"><span>{date.getDate()}</span></span>}
        </div>;
      })}
    </div>
    {!days.length && <p className="month-empty" role="status">{translate("この月の会議はありません。")}</p>}
  </>;
}
