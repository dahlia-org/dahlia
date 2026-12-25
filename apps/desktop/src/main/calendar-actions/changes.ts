import type { CalendarEditReview, CalendarFields, InvitationResponse } from "../../contract/calendar-review";
import type { CalendarLoad, CalendarRange } from "../../contract/calendar";
import type { AppleCalendarWriter, AppleMutation } from "../../platform/calendar-writer";
import { conferenceIn } from "../../platform/conference";
import { instant, string, term, text, tool, type Args } from "../tool-input";
import { calendarMatch, calendarQuery, eventDetail, macCalendarID } from "./query";

const timestamp={...text,format:"date-time"};
const fields={title:{...text,maxLength:512},start:timestamp,end:timestamp,all_day:{type:"boolean"},
  description:{...text,maxLength:8192},location:{...text,maxLength:1024}};
const provider={...text,enum:["mac"]};
const existing={provider,event_id:text,calendar_id:text,event_start:timestamp};
const target="Use the current start (event_start), event_id and calendar_id from calendar_event_list. Only this occurrence changes.";
const times="Use timestamps with offsets. For all-day events use local midnight and an exclusive end date.";
export const mutationSchemas=[
  tool("calendar_event_create",`Propose a new event on a selected writable Mac calendar. Defaults to the selected system default. No invitations. ${times}`,
    {...fields,calendar_id:text,provider},["title","start","end"]),
  tool("calendar_event_update",`Propose changing only the supplied fields. ${target} ${times}`,{...existing,...fields},Object.keys(existing)),
  tool("calendar_event_delete",`Propose deleting an event. ${target}`,existing),
  tool("calendar_event_respond",`Propose responding to an invitation. ${target}`,
    {...existing,response:{...text,enum:["accepted","tentative","declined"]}}),
];

type Apple={writer:AppleCalendarWriter;selected:string[]|null;invalidate:()=>void};
type Source={apple?:Apple;read:(range:CalendarRange,signal:AbortSignal,provider:"mac")=>Promise<CalendarLoad>};

function field(value:unknown,limit:number) {
  if (value===undefined) return;
  const literal=string(value);
  if (literal.length>limit || literal.includes("\0")) throw new Error("Invalid calendar field");
  return literal;
}

function changes(args:Args):CalendarFields {
  const title=field(args.title,512);
  const allDay=args.all_day;
  if (title!==undefined && !title.trim() || allDay!==undefined && typeof allDay!=="boolean") throw new Error("Invalid event");
  const values={title,allDay,location:field(args.location,1024),description:field(args.description,8192),
    start:args.start===undefined ? undefined : instant(args.start),end:args.end===undefined ? undefined : instant(args.end)};
  if (Object.values(values).every(value=>value===undefined)) throw new Error("No calendar changes");
  return values;
}

function validateDates(fields:CalendarFields,original?:{start:number;end:number;allDay?:boolean}) {
  const start=fields.start ?? original?.start, end=fields.end ?? original?.end;
  if (start===undefined || end===undefined || start>=end) throw new Error("Invalid calendar range");
  if ((fields.allDay ?? original?.allDay) && (fields.start!==undefined || fields.end!==undefined || fields.allDay!==undefined) &&
    [start,end].some(value=>new Date(value).setHours(0,0,0,0)!==value)) throw new Error("All-day events need local dates");
}

function response(value:unknown):InvitationResponse {
  if (value==="accepted" || value==="declined" || value==="tentative") return value;
  throw new Error("Invalid invitation response");
}

function selected(apple:Apple,id:string) {
  return apple.selected===null || apple.selected.includes(id);
}

async function creation(apple:Apple,args:Args,signal:AbortSignal):Promise<AppleMutation> {
  const fields=changes(args);
  if (!fields.title) throw new Error("Missing title");
  validateDates(fields);
  const requested=term(args.calendar_id);
  const matches=(await apple.writer.calendars(signal)).filter(item=>item.writable && selected(apple,item.id) &&
    (requested ? macCalendarID(item.id)===requested : item.primary));
  if (matches.length!==1) throw new Error("Select one writable calendar");
  return {action:"create",calendarID:matches[0]!.id,fields};
}

async function existingMutation(source:Source,apple:Apple,name:string,args:Args,signal:AbortSignal):Promise<AppleMutation> {
  const query=calendarQuery("calendar_event_get",{...args,start:args.event_start},"mac");
  if (query.action!=="get" || query.target.start===undefined || !query.target.calendarID) throw new Error("Missing occurrence");
  const {entries}=await source.read(query.range,signal,"mac");
  const item=calendarMatch("mac",query.target,entries);
  if (!item.calendarID || !selected(apple,item.calendarID)) throw new Error("Calendar unavailable");
  const occurrence={event:item.event,eventStart:item.start,calendarID:item.calendarID};
  if (name==="calendar_event_delete") return {...occurrence,action:"delete"};
  if (name==="calendar_event_respond") return {...occurrence,action:"respond",response:response(args.response)};
  if (name!=="calendar_event_update") throw new Error("Unknown calendar change");
  const fields=changes(args);
  validateDates(fields,item);
  return {...occurrence,action:"update",fields};
}

type Preview=Awaited<ReturnType<Apple["writer"]["prepare"]>>;

function editReview(request:AppleMutation,preview:Preview):CalendarEditReview {
  const {calendar,current,revision}=preview;
  if (!revision || !calendar.writable || calendar.id!==request.calendarID) throw new Error("Calendar changed");
  const destination={kind:"calendarEdit" as const,calendarID:macCalendarID(calendar.id),title:calendar.title,account:calendar.account};
  if (request.action==="create") return {...destination,action:"create",fields:request.fields};
  if (!current || current.calendarID!==calendar.id || current.event!==request.event || current.start!==request.eventStart) {
    throw new Error("Event changed");
  }
  const event=eventDetail("mac",{...current,url:conferenceIn(current.url,current.description,current.location)});
  const base={...destination,current:event,recurring:!!current.series};
  if (request.action==="delete") return {...base,action:"delete"};
  if (request.action==="update") {
    validateDates(request.fields,current);
    return {...base,action:"update",fields:request.fields};
  }
  if (preview.invitation!=="allowed") throw new Error("Invitation cannot be answered");
  return {...base,action:"respond",response:request.response};
}

export async function prepareChange(source:Source,name:string,args:Args,signal:AbortSignal,validate:()=>void) {
  const {apple}=source;
  if (!apple || args.provider!==undefined && args.provider!=="mac") throw new Error("Mac calendar required");
  const request=name==="calendar_event_create" ? await creation(apple,args,signal) : await existingMutation(source,apple,name,args,signal);
  validate();
  const preview=await apple.writer.prepare(request,signal);
  validate();
  const review=editReview(request,preview);
  return {review,async commit() {
    validate();
    try { await apple.writer.commit(request,preview.revision,signal,validate); }
    finally { apple.invalidate(); }
    return {success:true,provider:"mac",action:request.action};
  }};
}
