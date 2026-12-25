import { expect, test } from "bun:test";
import { installSmokeClock, smokeClockOffset } from "./smoke-clock";
import { scheduleDay } from "../src/ui/calendar/schedule-day";

test("calendar smoke stays within today even when launched just before midnight",()=>{
  for (const hour of [0,12,23]) {
    const actual=new Date(2026,11,31,hour,55).getTime();
    const now=actual+smokeClockOffset(actual);
    expect(new Date(now).getHours()).toBe(12);
    const start=now+600_000;
    const next=new Date(now).setHours(24,0,0,0);
    const events=[{event:"today",title:"Today",start,end:start+3_600_000,autoRecord:false},
      {event:"tomorrow",title:"Tomorrow",start:next+600_000,end:next+4_200_000,autoRecord:false}];
    expect(scheduleDay(now,events,now).items.map(item=>item.event)).toEqual(["today"]);
    expect(scheduleDay(next,events,now).items.map(item=>item.event)).toEqual(["tomorrow"]);
  }
});

test("the shared smoke clock advances and preserves Date construction and static methods",async()=>{
  const original=Date;
  const before=original.now();
  try {
    installSmokeClock(3_600_000);
    const start=Date.now();
    expect(start).toBeGreaterThanOrEqual(before+3_600_000);
    expect(new Date().getTime()).toBeGreaterThanOrEqual(start);
    expect(Date.parse(Date())).toBeGreaterThanOrEqual(start-999);
    expect(new Date(0).getTime()).toBe(0);
    expect(new Date(2026,11,31,23,55).getHours()).toBe(23);
    expect(Date.parse("2026-12-31T00:00:00Z")).toBe(original.parse("2026-12-31T00:00:00Z"));
    expect(Date.UTC(2026,11,31)).toBe(original.UTC(2026,11,31));
    await Bun.sleep(5);
    expect(Date.now()).toBeGreaterThan(start);
  } finally {globalThis.Date=original;}
});
