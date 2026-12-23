import type { CalendarEntry, CalendarLoad, CalendarRange } from "../contract/calendar";
import { includesCalendar, type CalendarChoice, type CalendarProvider, type CalendarScope } from "../contract/calendar-selection";
import { googleEvents, readEvents } from "../platform/calendar";
import type { GoogleClient } from "../platform/google";

type Page = {entries:CalendarEntry[];incomplete:boolean;calendars?:CalendarChoice[]};
type CalendarReaders = {mac:(ids:string[]|null)=>Promise<Page>;google:(id:string)=>Promise<CalendarEntry[]>};
const parallelReads=3;
const entryLimit=2000;

async function googlePage(ids:string[],read:CalendarReaders["google"],signal?:AbortSignal):Promise<Page> {
  const entries:CalendarEntry[]=[];
  let loaded=0;
  for (let offset=0;offset<ids.length;offset+=parallelReads) {
    signal?.throwIfAborted();
    const batch=await Promise.allSettled(ids.slice(offset,offset+parallelReads).map(id=>read(id)));
    for (const result of batch) {
      if (result.status==="rejected") continue;
      loaded++;
      if (entries.length+result.value.length>entryLimit) throw new Error("カレンダーの取得上限を超えました。");
      entries.push(...result.value);
    }
  }
  if (!loaded) throw new Error("Google カレンダーを読み込めません。接続と予定表の選択を確認してください。");
  return {entries,incomplete:loaded!==ids.length};
}

export async function selectedEvents(scope:CalendarScope,read:CalendarReaders,signal?:AbortSignal):Promise<CalendarLoad> {
  signal?.throwIfAborted();
  const {calendar,calendarSource,calendarSelection}=scope;
  if (!calendar) return {entries:[],missing:[]};
  const sources=(["mac","google"] as const).filter(provider=>includesCalendar(calendarSource,provider));
  const results=await Promise.allSettled(sources.map(async provider=>provider==="mac" ? read.mac(calendarSelection.mac)
    : googlePage(calendarSelection.google,read.google,signal)));
  signal?.throwIfAborted();
  if (results.every(result=>result.status==="rejected")) throw results[0]!.reason;
  const entries:CalendarEntry[]=[], missing:CalendarProvider[]=[];
  let macCalendars:CalendarChoice[]|undefined;
  for (const [index,result] of results.entries()) {
    const provider=sources[index]!;
    if (result.status==="rejected" || result.value.incomplete) missing.push(provider);
    if (result.status!=="fulfilled") continue;
    if (provider==="mac") macCalendars=result.value.calendars;
    for (const item of result.value.entries) entries.push({...item,provider});
  }
  entries.sort((left,right)=>left.start-right.start || left.end-right.end);
  return {entries,missing,macCalendars};
}

export function calendarReader(helper:string,settings:()=>CalendarScope,access:()=>Promise<GoogleClient>) {
  return (range?:CalendarRange,signal?:AbortSignal,provider?:CalendarProvider)=>{
    let client:Promise<GoogleClient>|undefined;
    const from=range?.from ?? Date.now();
    const scope=settings();
    if (provider && !includesCalendar(scope.calendarSource,provider)) throw new Error("Calendar source changed");
    return selectedEvents(provider ? {...scope,calendarSource:provider} : scope,{
      mac:ids=>readEvents(helper,ids,range,signal),
      google:async id=>googleEvents(await (client ??= access()),id,from,range?.to,signal),
    },signal);
  };
}
