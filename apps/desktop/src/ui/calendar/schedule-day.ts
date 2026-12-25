import type { AgendaItem, CalendarGap } from "../../contract/calendar";

export function scheduleDay(day:number, events:AgendaItem[], now=Date.now()) {
  const date = new Date(Math.max(day,now));
  const start = date.setHours(0,0,0,0);
  const previous = date.setDate(date.getDate()-1);
  const next = date.setDate(date.getDate()+2);
  return {
    start, previous, next, canGoBack:start > now, canGoForward:next < now+7*86400_000,
    items:events.filter(item=>item.start<next && item.end>start),
  };
}

export const hour=3_600_000;
export const hourHeight=56;
export const dayPosition=(time:number,start:number)=>(time-start)/hour*hourHeight;

export function dayBands(items:AgendaItem[],start:number,next:number,gaps:CalendarGap[]=[]) {
  const timed=items.filter(item=>!item.allDay);
  const free=gaps.filter(gap=>gap.start>=start && gap.end<=next && gap.end-gap.start>=hour/2);
  const intervals:(AgendaItem | CalendarGap)[]=[...timed,...free];
  const bands=intervals.sort((a,b)=>a.start-b.start || b.end-a.end).map(item=>{
    const top=Math.max(0,Math.min(dayPosition(item.start,start),dayPosition(next,start)-22));
    const bottom=Math.max(top+22,dayPosition(Math.min(next,item.end),start));
    return {item,top,height:bottom-top,column:0,columns:1};
  });
  // Use the minimum clickable height when assigning overlapping events to columns.
  let first=0, bottom=0;
  const ends:number[]=[];
  for (const [index,band] of bands.entries()) {
    if (band.top>=bottom) {
      for (let i=first;i<index;i++) bands[i]!.columns=ends.length;
      first=index;
      ends.length=0;
    }
    const available=ends.findIndex(end=>end<=band.top);
    band.column=available<0 ? ends.length : available;
    ends[band.column]=band.top+band.height;
    bottom=Math.max(bottom,band.top+band.height);
  }
  for (let i=first;i<bands.length;i++) bands[i]!.columns=ends.length;
  return bands;
}
