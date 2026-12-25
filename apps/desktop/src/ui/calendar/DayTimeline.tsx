import { useLayoutEffect, useRef } from "react";
import type { AgendaItem, CalendarGap } from "../../contract/calendar";
import { translate } from "../language";
import { clock } from "../time";
import { EventStatus } from "./EventStatus";
import { eventDuration, occurrenceKey } from "./event-time";
import { dayBands, dayPosition, hour, hourHeight } from "./schedule-day";

type Props={
  start:number; next:number; date:string; items:AgendaItem[]; gaps?:CalendarGap[];
  current:AgendaItem; choose:(item:AgendaItem)=>void;
};

export function DayTimeline({start,next,date,items,gaps,current,choose}:Props) {
  const grid=useRef<HTMLDivElement>(null);
  const bands=dayBands(items,start,next,gaps);
  const initial=bands.find(band=>band.item===current) ?? bands.find(band=>"event" in band.item);
  const initialTop=useRef(initial?.top ?? 8*hourHeight);
  useLayoutEffect(()=>{
    if (grid.current) grid.current.scrollTop=Math.max(0,initialTop.current-hourHeight);
  },[]);
  return <div className="schedule-timeline" aria-label={date}>
    {items.filter(item=>item.allDay).map(item=><button className="day-all" key={occurrenceKey(item)}
      aria-pressed={current===item} onClick={()=>choose(item)}>
      <EventStatus item={item} mode="dot"/>{translate("終日")} <strong>{item.title}</strong>
    </button>)}
    <div className="day-scroll" ref={grid}>
      <div className="day-hours" style={{height:dayPosition(next,start)}}>
        {Array.from({length:Math.ceil((next-start)/hour)},(_,index)=>
          <div key={index} className="day-hour" aria-hidden="true" style={{top:index*hourHeight}}>
            <span>{clock(start+index*hour)}</span>
          </div>)}
        {bands.map(({item,top,height,column,columns})=>{
          const position={left:100*column/columns+"%",width:"calc("+100/columns+"% - 2px)"};
          if (!("event" in item)) return <span key={item.start} className="schedule-gap" style={{...position,top:top+height/2}}>
            <span>{translate("空き {0}",eventDuration(item))}</span>
          </span>;
          return <button key={occurrenceKey(item)}
            className="day-band" data-short={height<40} aria-pressed={item===current} onClick={()=>choose(item)}
            style={{...position,top,height:height-2}}>
            <EventStatus item={item} mode="dot"/>
            <strong>{item.title}</strong>
            <time>{clock(item.start)}–{clock(item.end)}</time>
          </button>;
        })}
      </div>
    </div>
  </div>;
}
