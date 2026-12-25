import type { CalendarEntry } from "../contract/calendar";
import type { CalendarFields, InvitationResponse } from "../contract/calendar-review";
import type { CalendarChoice } from "../contract/calendar-selection";
import { calendarCommand, macCalendars } from "./calendar";

export class CalendarChangedError extends Error {}

type Occurrence = {event:string;eventStart:number};
export type AppleMutation = {calendarID:string} & (
  | {action:"create";fields:CalendarFields}
  | Occurrence & ({action:"update";fields:CalendarFields} | {action:"delete"} | {action:"respond";response:InvitationResponse})
);
type Preview = {calendar:CalendarChoice;current?:CalendarEntry;revision:string;invitation?:"allowed"|"series"|"unavailable"};
export type AppleCalendarWriter = {
  calendars:(signal:AbortSignal)=>Promise<CalendarChoice[]>;
  prepare:(request:AppleMutation,signal:AbortSignal)=>Promise<Preview>;
  commit:(request:AppleMutation,revision:string,signal:AbortSignal,validate:()=>void)=>Promise<void>;
};

async function readLine(reader:ReadableStreamDefaultReader<Uint8Array>) {
  let line="";
  while (!line.endsWith("\n")) {
    const {done,value}=await reader.read();
    if (done || value.length>128 || line.length>128) throw new Error("Calendar helper did not confirm the operation");
    line+=new TextDecoder().decode(value);
  }
  return line.slice(0,-1);
}

export function appleCalendarWriter(helper:string):AppleCalendarWriter {
  return {
    calendars:signal=>macCalendars(helper,signal),
    prepare:(request,signal)=>calendarCommand<Preview>(helper,["calendar-preview"],signal,request),
    async commit(request,revision,cancellation,validate) {
      const signal=AbortSignal.any([cancellation,AbortSignal.timeout(30_000)]);
      signal.throwIfAborted();
      const child=Bun.spawn([helper,"calendar-commit"],{stdin:"pipe",stdout:"pipe",stderr:"ignore",signal});
      const reader=child.stdout.getReader();
      try {
        child.stdin.write(JSON.stringify(request)+"\n");
        await child.stdin.flush();
        if (!revision || await readLine(reader)!==revision) throw new CalendarChangedError("Calendar changed since approval");
        signal.throwIfAborted();
        validate();
        signal.throwIfAborted();
        child.stdin.write("commit\n");
        await child.stdin.end();
        const result=await readLine(reader);
        if (result==="changed") throw new CalendarChangedError("Calendar changed since approval");
        if (/^failed:-?\d+$/.test(result)) console.error("calendar-commit",result);
        if (result!=="saved" || await child.exited!==0) throw new Error("Calendar change not confirmed");
      } finally {
        reader.releaseLock();
        if (child.exitCode===null) child.kill();
        await child.exited;
      }
    },
  };
}
