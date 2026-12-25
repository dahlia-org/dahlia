import {expect,test} from "bun:test";
import {dayBands,hour,hourHeight,scheduleDay} from "../src/ui/calendar/schedule-day";

test("schedule moves by local day across year and empty days, including overlapping events only",()=>{
  const now=new Date(2026,11,31,12).getTime();
  const next=new Date(2027,0,1).getTime();
  const item={event:"a",title:"定例",start:now,end:next,autoRecord:false};
  const events=[item,{...item,event:"b",end:next+1},{...item,event:"c",start:next,end:next+1}];
  const today=scheduleDay(now,events,now);
  expect(today.items.map(item=>item.event)).toEqual(["a","b"]);
  expect(today.canGoBack).toBe(false);
  expect(today.next).toBe(next);
  const tomorrow=scheduleDay(next,events,now);
  expect(tomorrow.items.map(item=>item.event)).toEqual(["b","c"]);
  expect(tomorrow.previous).toBe(today.start);
  expect(tomorrow.canGoBack).toBe(true);
  expect(scheduleDay(tomorrow.next,events,now).items).toEqual([]);
  expect(scheduleDay(new Date(2027,0,7).getTime(),events,now).canGoForward).toBe(false);
});

test("day bands track duration, share columns only while overlapping and clip to the day",()=>{
  const item=(start:number,end:number)=>({start:start*hour,end:end*hour,title:"test",event:String(start),autoRecord:false});
  const bands=dayBands([{...item(0,24),allDay:true},item(-1,1),item(10,12),item(11,11.5),item(11.5,12),item(12,13),item(23,25)],0,24*hour);
  expect(bands.map(({top,height,column,columns})=>[top/hourHeight,height/hourHeight,column,columns])).toEqual([
    [0,1,0,1],[10,2,0,2],[11,0.5,1,2],[11.5,0.5,1,2],[12,1,0,1],[23,1,0,1],
  ]);
  expect(dayBands([item(10,10.1),item(10.1,11)],0,24*hour).map(band=>band.column)).toEqual([0,1]);
});

test("free intervals share space with non-blocking events without losing their duration",()=>{
  const gap={start:12*hour,end:14*hour};
  const item={...gap,end:13*hour,event:"free",title:"任意",autoRecord:false};
  const bands=dayBands([item],0,24*hour,[gap,{start:15*hour,end:15.25*hour}]);
  expect(bands.map(({item,column,columns,height})=>[item,column,columns,height])).toEqual([
    [gap,0,2,2*hourHeight],[item,1,2,hourHeight],
  ]);
});
