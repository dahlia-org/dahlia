import { expect, test } from "bun:test";
import { checkedSelection, defaultSelection, sameCalendarScope, withoutGoogle } from "../src/contract/calendar-selection";
import { defaultCalendar } from "../src/contract/calendar";
import { selectedEvents } from "../src/main/calendar-reader";
import { mergePreferences, updateDraft } from "../src/ui/settings/preference-draft";
import { LibraryFixture } from "./fixtures/library";

const selection={mac:["work","personal"],google:["team","primary"]};
const both={calendar:true,calendarSource:"both" as const,calendarSelection:selection};
const eventAt=(start:number)=>({event:String(start),series:"",start,end:start+1,title:"Event",url:"",participants:""});

test("only selected calendars are read; partial results remain ordered and attributed",async()=>{
  const calls:unknown[]=[];
  const readers={mac:async(ids:string[]|null)=>{calls.push(ids);return {entries:[eventAt(10)],incomplete:false};},
    google:async(id:string)=>{calls.push(id);if (id==="team") throw new Error("Unavailable");return [eventAt(5)];}};
  expect(await selectedEvents({...both,calendar:false},readers)).toEqual({entries:[],missing:[]});
  expect(calls).toEqual([]);
  expect(await selectedEvents(both,readers)).toEqual({entries:[{...eventAt(5),provider:"google"},{...eventAt(10),provider:"mac"}],missing:["google"]});
  expect(calls).toEqual([selection.mac,...selection.google]);
  calls.length=0;
  await selectedEvents({...both,calendarSource:"mac"},readers);
  expect(calls).toEqual([selection.mac]);
});

test("failed providers never become a complete empty calendar; cancellation stops later batches",async()=>{
  const mac=async()=>{throw new Error("Permission denied");};
  expect(await selectedEvents(both,{mac,google:async()=>[]})).toEqual({entries:[],missing:["mac"]});
  await expect(selectedEvents(both,{mac,google:mac})).rejects.toThrow("Permission denied");
  const controller=new AbortController();
  let active=0,peak=0,calls=0;
  const scope={...both,calendarSelection:{...selection,google:["one","two","three","four"]}};
  const google=async()=>{
    calls++;
    peak=Math.max(peak,++active);
    await Promise.resolve();
    active--;
    controller.abort();
    return [];
  };
  await expect(selectedEvents(scope,{mac,google},controller.signal)).rejects.toThrow();
  expect([calls,peak]).toEqual([3,3]);
  await expect(selectedEvents(scope,{mac,google},controller.signal)).rejects.toThrow();
  expect(calls).toBe(3);
});

test("calendar selections reject invalid or empty subsets rather than widening access",()=>{
  expect(checkedSelection(defaultSelection)).toEqual({mac:null,google:["primary"]});
  expect(checkedSelection(selection)).toEqual({mac:["personal","work"],google:["primary","team"]});
  for (const ids of [[],[""],[1],[" a\n"],[".."],["duplicate","duplicate"],null,{},["x".repeat(1025)]]) {
    expect(()=>checkedSelection({...selection,google:ids as string[]})).toThrow();
    if (ids!==null) expect(()=>checkedSelection({...selection,mac:ids as string[]})).toThrow();
  }
  expect(()=>checkedSelection({...selection,google:Array.from({length:21},(_,index)=>String(index))})).toThrow();
});

test("selected calendars survive reopening; scope changes, not order, clear automatic recording",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const next={...store.preferences.read(),calendar:true,calendarSource:"both" as const,calendarSelection:selection};
  store.preferences.save(next);
  const slot={event:"event",start:Date.now()+60000};
  store.library.reserve(slot,true);
  const reopened=fixture.reopen();
  expect(reopened.preferences.read().calendarSelection).toEqual(checkedSelection(selection));
  reopened.preferences.save(next);
  expect(reopened.library.reservations()).toHaveLength(1);
  reopened.preferences.save({...next,calendarSelection:{...selection,mac:["work"]}});
  expect(reopened.library.reservations()).toHaveLength(0);
  const mac={...defaultCalendar,calendar:true,calendarSelection:selection};
  expect(sameCalendarScope(mac,{...mac,calendarSelection:{...selection,google:["other"]}})).toBeTrue();
  expect(withoutGoogle(next)).toEqual({calendar:true,calendarSource:"mac",calendarSelection:{mac:selection.mac,google:["primary"]}});
  expect(withoutGoogle({...next,calendarSource:"google"}).calendar).toBeFalse();
});

test("calendar selections and provider changes conflict as one draft",()=>{
  using fixture=new LibraryFixture();
  const base=fixture.store.preferences.read();
  const value=updateDraft(base,{calendarSelection:selection});
  const merged=mergePreferences({base,value,conflicts:[]},{...base,calendar:true,calendarSource:"google"});
  expect(merged.conflicts).toEqual(expect.arrayContaining(["calendarSelection","calendarSource","calendar"]));
  expect(merged.value.calendarSelection).toEqual(selection);
  expect(merged.value.calendar).toBeFalse();
});
