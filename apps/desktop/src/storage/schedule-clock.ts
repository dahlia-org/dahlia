import type { Database } from "bun:sqlite";
import { isMeetingSignal, weekdays, type Schedule, type ScheduleDraft, type Trigger } from "../contract/tasks";
import { readAutomation } from "./schedule-row";
import { calendarRule } from "../contract/calendar-signals";

type Timing = {trigger:Trigger; minutes:number};
type Clock = {anchor:number; lastDay:number|null};
const civilDay = 86400000;

function localDay(instant:number) {
  const date = new Date(instant);
  return Date.UTC(date.getFullYear(), date.getMonth(), date.getDate());
}

function atMinute(day:number, minutes:number) {
  const date = new Date(day);
  let instant = new Date(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate(), Math.floor(minutes/60), minutes%60).getTime();
  if (localDay(instant) !== day) return;
  while (true) {
    const prior = new Date(instant-60000);
    if (prior.getHours()*60+prior.getMinutes() < minutes || localDay(prior.getTime()) !== day) return instant;
    instant = prior.getTime();
  }
}

function occurrence({trigger, minutes}:Timing, now:number, direction:1|-1, lastDay?:number|null) {
  const weekday = trigger === "weeklyReview" ? 1 : weekdays.findIndex(value => value === trigger);
  const business = trigger === "weekday" || trigger === "rollingReview";
  if ((weekday === -1 && trigger !== "daily" && !business) || minutes < 0 || minutes >= 1440) {
    throw new Error("間隔は15分以上、時刻は0時から23時59分までです。");
  }
  let day = localDay(now);
  if (direction === 1 && lastDay != null) day = Math.max(day, lastDay + civilDay);
  for (let offset=0; offset<=14; offset++, day+=direction*civilDay) {
    const current = new Date(day).getUTCDay();
    if ((business && (current === 0 || current === 6)) || (weekday !== -1 && current !== weekday)) continue;
    const instant = atMinute(day, minutes);
    if (instant !== undefined && (direction === 1 ? instant > now : instant <= now)) return {day,instant};
  }
  throw new Error("時刻を指定してください。");
}

function civilMinute(at:number) {
  const date=new Date(at);
  return localDay(at)+(date.getHours()*60+date.getMinutes())*60000;
}

export function nextCron(expression:unknown,now=Date.now(),lastMinute:number|null=null) {
  if (typeof expression!=="string" || expression.length>256 || !/^[a-zA-Z0-9*,/ -]+$/.test(expression) || expression.trim().split(/ +/).length!==5) return null;
  try {
    // Parse wall time independently of DST, then apply the same gap policy as daily schedules.
    let from=Math.max(civilMinute(now),lastMinute ?? -Infinity);
    for (;;) {
      const next=Bun.cron.parse(expression.trim(),from,{tz:"UTC"});
      if (!next) return null;
      const minute=next.getUTCHours()*60+next.getUTCMinutes();
      const day=next.getTime()-minute*60000;
      const due=atMinute(day,minute);
      if (due===undefined) {
        from=day+civilDay-60000;
        continue;
      }
      // A schedule created during the second occurrence of a repeated hour uses that offset.
      return due>now ? due : next.getTime()+new Date(now).getTimezoneOffset()*60000;
    }
  }
  catch { return null; }
}

export function nextRun<T extends ScheduleDraft>(input:T, now:number) {
  const {trigger,minutes} = input;
  if (trigger==="cron") {
    const due=nextCron(input.cron,now);
    if (due===null || minutes!==0 || input.calendar!==undefined) throw new Error("cron 式を確認してください。");
    return due;
  }
  if (input.cron!==undefined) throw new Error("cron 式を確認してください。");
  if (trigger === "calendar") {
    calendarRule(input.calendar);
    return null;
  }
  if (input.calendar !== undefined) throw new Error("カレンダーの通知条件を確認してください。");
  if (isMeetingSignal(trigger) || trigger === "started" || trigger === "finished" || trigger === "preparation") return null;
  if (!Number.isInteger(minutes)) throw new Error("時刻を指定してください。");
  if (trigger === "interval" && minutes >= 15 && minutes <= 525600) return now + minutes * 60000;
  return occurrence(input, now, 1).instant;
}

function saveClock(db:Database, id:string, zone:string, {anchor,lastDay}:Clock) {
  db.run<[string,string,number,number|null]>(`INSERT INTO schedule_clocks(schedule,zone,anchor,lastDay) VALUES (?,?,?,?)
    ON CONFLICT(schedule) DO UPDATE SET zone=excluded.zone,anchor=excluded.anchor,lastDay=excluded.lastDay`,
    [id,zone,anchor,lastDay]);
}

export function resetClock(db:Database, id:string, trigger:Trigger, due:number|null, now:number) {
  db.run<[string]>("DELETE FROM calendar_watches WHERE schedule=?",[id]);
  if (trigger==="calendar") db.run<[string,number]>("INSERT INTO calendar_watches(schedule,since) VALUES(?,?)",[id,now]);
  if (due === null || trigger === "interval") db.run<[string]>("DELETE FROM schedule_clocks WHERE schedule=?",[id]);
  else saveClock(db,id,Intl.DateTimeFormat().resolvedOptions().timeZone,{anchor:now,lastDay:null});
}

export function resumeSchedule(db:Database, schedule:Schedule, now:number) {
  const due = nextRun(schedule,now);
  db.transaction(()=>{
    db.run<[number|null,string]>("UPDATE schedules SET enabled=1,due=? WHERE id=?",[due,schedule.id]);
    resetClock(db,schedule.id,schedule.trigger,due,now);
  })();
}

export function dispatchTimers(db:Database, workspace:string, now:number, enqueue:(schedule:Schedule)=>void) {
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
  const matches = db.query<Schedule & Clock & {paused:number;automation:string|null}, [string,number,string]>(`SELECT s.*,a.paused,c.anchor,c.lastDay
    FROM schedules s JOIN agents a ON a.id=s.agent LEFT JOIN schedule_clocks c ON c.schedule=s.id
    WHERE a.workspace=? AND s.enabled=1 AND s.due IS NOT NULL AND (s.due<=? OR c.zone<>?)`).all(workspace,now,zone);
  for (const schedule of matches) {
    const {id,trigger}=schedule;
    const {fire,due,clock}=advanceClock({...schedule,cron:trigger==="cron" ? readAutomation(schedule.automation).cron : undefined},now);
    if (clock) saveClock(db,id,zone,clock);
    if (fire && !schedule.paused) enqueue(schedule);
    db.run<[number|null,string]>("UPDATE schedules SET due=? WHERE id=?",[due,id]);
  }
  return matches.length;
}

export function advanceClock(schedule:ScheduleDraft & Clock,now:number) {
  const {trigger,anchor,lastDay,cron}=schedule;
  if (trigger==="interval") return {fire:true,due:nextRun(schedule,now)};
  if (trigger==="cron") {
    const first=nextCron(cron,anchor,lastDay);
    if (first===null || first>now) return {fire:false,due:first,clock:{anchor,lastDay}};
    // For cron, keep the last covered local minute across restarts and westbound travel.
    let through=civilMinute(now);
    // On the second pass through a repeated hour, include slots passed before the clock rolled back.
    const earlier=atMinute(localDay(now),(through-localDay(now))/60000) ?? now;
    for (let at=Math.max(first,earlier);at<now;at+=60000) through=Math.max(through,civilMinute(at));
    return {fire:true,due:nextCron(cron,now,through),clock:{anchor:now,lastDay:through}};
  }
  const latest=occurrence(schedule,now,-1);
  const fire=latest.instant>anchor && (lastDay===null || latest.day>lastDay);
  const clock=fire ? {anchor:now,lastDay:latest.day} : {anchor,lastDay};
  return {fire,due:occurrence(schedule,Math.max(now,clock.anchor),1,clock.lastDay).instant,clock};
}
