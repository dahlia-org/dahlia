import type { CalendarEntry, CalendarRange } from "../contract/calendar";
import { calendarAttendees, eventAttendees, participantFields } from "../contract/calendar-attendees";
import type { CalendarChoice } from "../contract/calendar-selection";
import { conferenceIn, conferenceURL } from "./conference";
import type { GoogleClient } from "./google";
import { appleCalendarPage, googleCalendarPage } from "./calendar-page";

function deadline(signal?:AbortSignal) {
  const timeout = AbortSignal.timeout(60_000);
  return signal ? AbortSignal.any([signal,timeout]) : timeout;
}

export async function calendarCommand<Result>(helper:string,args:string[],signal?:AbortSignal,input?:object):Promise<Result> {
  signal?.throwIfAborted();
  const child = Bun.spawn([helper,...args],{stdin:input ? Buffer.from(JSON.stringify(input)) : "ignore",stdout:"pipe",stderr:"pipe",signal:deadline(signal)});
  const [code,output,error] = await Promise.all([child.exited,new Response(child.stdout).text(),new Response(child.stderr).text()]);
  if (code) throw new Error(error.trim() || "カレンダーを取得できませんでした。");
  return JSON.parse(output);
}

export function macCalendars(helper:string,signal?:AbortSignal) {
  return calendarCommand<CalendarChoice[]>(helper,["calendar-list"],signal);
}

export async function readEvents(helper:string,ids:string[]|null,range?:CalendarRange,signal?:AbortSignal) {
  const args=[ids===null ? "calendar" : "calendar-selected"];
  if (range) args.push(String(range.from),String(range.to));
  type NativeEntry=CalendarEntry & {eventIdentifier?:string;filterParticipants?:string[]};
  const page=await calendarCommand<{entries:NativeEntry[];incomplete:boolean;calendars:CalendarChoice[]}>(helper,args,signal,ids ?? undefined);
  const selected=ids && new Set(ids);
  if (selected && (page.entries.some(item=>!item.calendarID || !selected.has(item.calendarID)) || page.calendars.some(item=>!selected.has(item.id)))) {
    throw new Error("表示するカレンダーを選び直してください。");
  }
  return {...page,entries:page.entries.map(({eventIdentifier,filterParticipants,attendees,...item})=>({...item,
    attendees:calendarAttendees(attendees ?? []),[participantFields]:filterParticipants,calendarPage:appleCalendarPage(eventIdentifier),
    url:conferenceIn(item.url,item.description,item.location)}))};
}

type EventDate = {dateTime?: string; date?: string};
type GoogleEvent = {
  id:string; recurringEventId?:string; status:string; summary?:string; htmlLink?:string; hangoutLink?:string; location?:string;
  description?:string; eventType?:string; transparency?:string; organizer?:{self?:boolean;email?:string;displayName?:string};
  start?:EventDate; end?:EventDate; attendees?:{displayName?:string;email?:string;responseStatus?:string;self?:boolean;resource?:boolean}[];
  conferenceData?:{entryPoints?:{entryPointType:string;uri:string}[]};
};

async function* pages<Item>(client:GoogleClient,path:string,params:URLSearchParams,cancellation?:AbortSignal) {
  const signal=deadline(cancellation);
  for (let page=0;page<20;page++) {
    signal.throwIfAborted();
    const response=await client.request(`/calendar/v3/${path}?${params}`,{signal});
    const {items,nextPageToken}=await response.json() as {items?:Item[];nextPageToken?:string};
    yield* items ?? [];
    if (!nextPageToken) return;
    params.set("pageToken",nextPageToken);
  }
  throw new Error("カレンダーの取得上限を超えました。");
}

export async function googleCalendars(client:GoogleClient) {
  const calendars=[{id:"primary",title:"メイン カレンダー"}];
  const params=new URLSearchParams({maxResults:"250",minAccessRole:"reader",fields:"nextPageToken,items(id,summary,summaryOverride,primary)"});
  for await (const item of pages<{id:string;primary?:boolean;summary:string;summaryOverride?:string}>(client,"users/me/calendarList",params)) {
    if (!item.primary && item.id) calendars.push({id:item.id,title:item.summaryOverride || item.summary || item.id});
  }
  return calendars;
}

function meetingLink(item:GoogleEvent) {
  const entries = item.conferenceData?.entryPoints ?? [];
  const video = entries.filter(entry => entry.entryPointType === "video").map(entry => entry.uri);
  for (const value of [...video, item.hangoutLink, ...entries.map(entry => entry.uri)]) {
    const url = conferenceURL(value);
    if (url) return url.href;
  }
  return conferenceIn(item.description?.replaceAll("&amp;", "&"), item.location);
}

function eventTime(value?: EventDate) {
  if (value?.dateTime) return Date.parse(value.dateTime);
  if (!value?.date || !/^\d{4}-\d{2}-\d{2}$/.test(value.date)) return NaN;
  return Date.parse(`${value.date}T00:00:00`);
}

function previewText(html = "") {
  return html.slice(0, 8192).replace(/<(?:br\s*\/?|\/p|\/div|\/li)>/gi, "\n").replace(/<[^>]*>/g, "")
    .replaceAll("&nbsp;", " ").replaceAll("&lt;", "<").replaceAll("&gt;", ">").replaceAll("&amp;", "&").trim();
}

export async function googleEvents(client:GoogleClient,calendar:string,now=Date.now(),until=now+7*86400_000,signal?:AbortSignal) {
  const params=new URLSearchParams({timeMin:new Date(now).toISOString(),timeMax:new Date(until).toISOString(),
    orderBy:"startTime",singleEvents:"true",maxResults:"100",showDeleted:"false",
    fields:"nextPageToken,items(id,recurringEventId,status,summary,description,htmlLink,hangoutLink,location,start,end,eventType,transparency,organizer(self,email,displayName),attendees(displayName,email,self,responseStatus,resource),conferenceData(entryPoints))"});
  const events:CalendarEntry[]=[];
  const key=(id:string)=>"google:"+new Bun.CryptoHasher("sha256").update(JSON.stringify([client.namespace,calendar,id])).digest("hex");
  for await (const item of pages<GoogleEvent>(client,`calendars/${encodeURIComponent(calendar)}/events`,params,signal)) {
    const start=eventTime(item.start),end=eventTime(item.end);
    if (!item.id || item.status==="cancelled" || !!item.start?.date !== !!item.end?.date || !(end>now && start<until && end>start)) continue;
    const self = item.attendees?.find(person => person.self);
    const response = self?.responseStatus;
    const confirmed = !item.attendees?.length || item.organizer?.self || response === "accepted";
    const attendees=item.attendees?.filter(person=>person.responseStatus!=="declined") ?? [];
    const participantNames=attendees.flatMap(person=>person.resource ? [] : person.displayName || person.email || []);
    const participants=participantNames.join(", ");
    const rooms=attendees.flatMap(person=>person.resource && person.displayName ? [person.displayName] : []);
    const invited = eventAttendees([...(item.organizer ? [item.organizer] : []),...item.attendees ?? []]);
    events.push({start,end,participants,participantNames,rooms,...invited,event:key(item.id),series:item.recurringEventId?key(item.recurringEventId):"",
      allDay:!!item.start?.date, away:item.eventType === "outOfOffice", hasGuests:!!item.attendees?.some(person => !person.self && !person.resource),
      participation:!item.attendees?.length ? "personal" : item.organizer?.self ? "organizer" : self ? "invitee" : "unknown",
      response:response === "declined" ? "declined" : confirmed ? "accepted" : response === "tentative" ? "tentative" :
        self && response !== "needsAction" ? "unknown" : "unconfirmed",
      free:item.transparency==="transparent",calendarID:key(""),
      shortened:(item.location?.length ?? 0)>1024 || (item.description?.length ?? 0)>8192 || undefined,
      location:item.location?.slice(0, 1024) ?? "", description:previewText(item.description),
      calendarPage:googleCalendarPage(item.htmlLink),url:meetingLink(item),title:item.summary || "予定"});
  }
  return events;
}
