import { afterEach, expect, setSystemTime, test } from "bun:test";
import { setLanguage } from "../src/ui/language-core";
import { clock, elapsed, relativeTime, replyTime } from "../src/ui/time";
import { visibleClock } from "../src/ui/visible-clock";

test("transcript timestamps keep hours while short timers stay compact", () => {
  expect(elapsed(0,"full")).toBe("00:00:00");
  expect(elapsed(3599999,"full")).toBe("00:59:59");
  expect(elapsed(3601000,"full")).toBe("01:00:01");
  expect(elapsed(61000)).toBe("01:01");
});

afterEach(()=>{
  setSystemTime();
  setLanguage("ja");
});

test("the visible clock shares one interval, stops when hidden and wakes with the correct time",()=>{
  const page=Object.assign(new EventTarget(),{visibilityState:"hidden" as DocumentVisibilityState});
  const timers=new Set<()=>void>();
  const clock=visibleClock(60_000,()=>page,(delay,fire)=>{
    expect(delay).toBe(60_000);
    timers.add(fire);
    return ()=>{timers.delete(fire);};
  });
  function visibility(state:DocumentVisibilityState) {
    page.visibilityState=state;
    page.dispatchEvent(new Event("visibilitychange"));
  }
  const first:number[]=[], second:number[]=[];
  const leaveFirst=clock.subscribe(()=>first.push(clock.read()));
  expect(timers.size).toBe(0);
  setSystemTime(100_000);
  visibility("visible");
  const leaveSecond=clock.subscribe(()=>second.push(clock.read()));
  expect(timers.size).toBe(1);
  setSystemTime(160_000);
  expect(clock.read()).toBe(100_000);
  for (const fire of timers) fire();
  expect(first).toEqual([100_000,160_000]);
  expect(second).toEqual([160_000]);
  leaveFirst();
  expect(timers.size).toBe(1);
  visibility("hidden");
  expect(timers.size).toBe(0);
  setSystemTime(900_000);
  visibility("visible");
  expect(second).toEqual([160_000,900_000]);
  expect(first).toHaveLength(2);
  leaveSecond();
  visibility("visible");
  expect(timers.size).toBe(0);
  setSystemTime(1_000_000);
  expect(clock.read()).toBe(1_000_000);
});

test("reply ages switch at minutes, hours and a day and follow the current language",()=>{
  const start=new Date(2026,1,3,9).getTime();
  expect(relativeTime(start,start-10_000)).toBe("たった今");
  expect(relativeTime(start,start+59_999)).toBe("たった今");
  for (const locale of ["ja","en","ja"] as const) {
    setLanguage(locale);
    const format=new Intl.RelativeTimeFormat(locale,{style:"narrow"});
    expect(relativeTime(start,start+60_000)).toBe(format.format(-1,"minute"));
    expect(relativeTime(start,start+3_599_999)).toBe(format.format(-59,"minute"));
    expect(relativeTime(start,start+3_600_000)).toBe(format.format(-1,"hour"));
    expect(relativeTime(start,start+86_400_000)).toBe(new Date(start).toLocaleDateString(locale,{month:"numeric",day:"numeric"}));
  }
});

test("chat reply labels switch from time to date at local midnight",()=>{
  const reply=new Date(2026,11,31,23,59).getTime();
  for (const locale of ["ja","en"] as const) {
    setLanguage(locale);
    expect(replyTime(reply,reply+1000)).toBe(clock(reply));
    expect(replyTime(reply,reply+60000)).toBe("2026-12-31");
    expect(replyTime(new Date(2026,0,3,0,1).getTime(),reply)).toBe("2026-01-03");
  }
});
