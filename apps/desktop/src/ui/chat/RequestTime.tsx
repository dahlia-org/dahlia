import { clock, date, elapsed, relativeTime, replyTime } from "../time";
import { useClock } from "../useClock";

type Timing={created:number;started:number|null;finished:number|null;status:string};

export function ElapsedTime({start}:{start:number}) {
  const now=useClock("second");
  return <time role="timer" aria-description={date(start)}>{elapsed(now-start)}</time>;
}

export function ThreadTime({timestamp,absolute}:{timestamp:number;absolute?:boolean}) {
  const now=useClock("minute");
  return <time aria-description={date(timestamp)} dateTime={new Date(timestamp).toISOString()}>{absolute ? replyTime(timestamp,now) : relativeTime(timestamp,now)}</time>;
}

export function RequestTime({item}:{item:Timing}) {
  if (item.status==="running" && item.started!==null) return <ElapsedTime start={item.started}/>;
  const value=item.status==="queued" ? item.created : item.finished;
  return value===null ? null : <time dateTime={new Date(value).toISOString()} aria-description={date(value)}>{clock(value)}</time>;
}
