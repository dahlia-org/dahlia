import type { Handlers } from "../contract/request";
import type { CalendarEntry, CalendarFilter, CalendarLoad, CalendarRange, CalendarRequests, EventInfo, Occurrence, PreparationEvent } from "../contract/calendar";
import { sameOccurrence } from "../contract/calendar";
import { calendarNotificationsEnabled } from "../contract/meeting-notification";
import { beforeMeeting, type PendingOccurrence, type SignalSnapshot } from "../contract/calendar-signals";
import { includesCalendar, sameCalendarScope, type CalendarProvider } from "../contract/calendar-selection";
import type { AppleCalendarWriter } from "../platform/calendar-writer";
import { conferenceURL } from "../platform/conference";
import { calendarPage } from "../platform/calendar-page";
import type { Store } from "../storage/store";
import { calendarJoining, type ConferenceRecorder } from "./calendar-joining";
import { CalendarReservations } from "./calendar-reservations";
import { visible } from "./calendar-visibility";
import { calendarReminder, type CalendarReminder } from "./calendar-reminder";

function eligible(item: CalendarEntry, now: number) {
  return !item.allDay && !item.away && item.response !== "declined" && item.start > now && item.start <= now + 86400000;
}

export class Calendar {
  private events:CalendarEntry[] = [];
  private pending?:Promise<CalendarLoad>;
  private missing:CalendarLoad["missing"]=[];
  private refreshed = 0;
  private notified = new Map<string,number>();
  private generation = 0;
  private scopeGeneration = 0;
  private reservations: CalendarReservations;

  constructor(private store: Pick<Store,"preferences"|"library"|"tasks"|"requireMeeting">, private read:(range?:CalendarRange,signal?:AbortSignal,provider?:CalendarProvider)=>Promise<CalendarLoad>, private notify:(reminder:CalendarReminder)=>void,
    private open:(url:string, applications:string[])=>boolean | Promise<boolean>, record?:(item:EventInfo)=>void,
    skipped?:()=>void) {
    this.reservations = new CalendarReservations(store, (provider, signal) => this.read(undefined, signal, provider), record, skipped);
  }

  reset() {
    this.scopeGeneration++;
    this.notified.clear();
    this.invalidateEvents();
  }

  private invalidateEvents() {
    this.reservations.invalidate();
    this.generation++;
    this.pending=undefined;
    this.refreshed=0;
    this.events=[];
    this.missing=[];
  }

  conversationSource(writer?:AppleCalendarWriter,changed?:()=>void) {
    const scope = this.store.preferences.read();
    if (!scope.calendar) return;
    const generation = this.scopeGeneration;
    const current=()=>generation===this.scopeGeneration && sameCalendarScope(scope,this.store.preferences.read());
    const apple=writer && includesCalendar(scope.calendarSource,"mac") ? {writer,selected:scope.calendarSelection.mac,
      invalidate:()=>{this.invalidateEvents();changed?.();}} : undefined;
    return {source:scope.calendarSource,current,apple,read:(range:CalendarRange,signal:AbortSignal,provider?:CalendarProvider)=>this.read(range,signal,provider)};
  }

  private async upcoming(force=false) {
    if (!this.store.preferences.read().calendar) {
      this.events = [];
      this.missing=[];
      this.refreshed = 0;
      return [];
    }
    if (force || Date.now()-this.refreshed > 60_000) {
      const generation=this.generation;
      this.refreshed = 0;
      this.pending ??= this.read().finally(()=>{ if (generation===this.generation) this.pending = undefined; });
      const items = await this.pending;
      if (generation!==this.generation || !this.store.preferences.read().calendar) return [];
      this.events = items.entries;
      this.missing = items.missing;
      this.refreshed = Date.now();
    }
    const filter = this.store.preferences.read();
    const now = Date.now();
    return this.events.filter(item => item.end > now && visible(item, filter));
  }

  private async resolve(slot: Occurrence) {
    const item = (await this.upcoming()).find(entry => sameOccurrence(entry, slot));
    if (!item) throw new Error("予定が見つかりません。カレンダーを確認してください。");
    return item;
  }

  private async refreshForJoin() {
    const generation = this.generation;
    if (this.pending) await this.pending;
    if (generation !== this.generation) return [];
    return this.upcoming(true);
  }

  async signalSnapshot():Promise<SignalSnapshot | undefined> {
    const generation=this.generation;
    const scope=this.store.preferences.read();
    if (!scope.calendar) return;
    const entries = await this.upcoming();
    if (generation!==this.generation || !sameCalendarScope(scope,this.store.preferences.read())) return;
    const now = Date.now();
    const preparations=entries.filter(item => eligible(item, now)).map(({event, start, series}) => ({event, start, series}));
    return {preparations,missing:this.missing,entries:this.events.map(({event,start,series,title,end,response,provider,allDay,calendarPage})=>
      ({event,start,series,title,end,response,provider,allDay,calendarPage}))};
  }

  async recheckPreparation(slot:PendingOccurrence):Promise<(() => PreparationEvent) | "retry" | "cancel"> {
    const generation = this.generation;
    const scope=this.store.preferences.read();
    await this.upcoming(true);
    const find = () => this.events.find(entry => sameOccurrence(entry, slot) && entry.series === slot.series &&
      (!slot.provider || (entry.provider ?? "mac")===slot.provider));
    const eligibleNow = (item:CalendarEntry,settings:CalendarFilter) => slot.rule ? beforeMeeting(item,slot.rule,Date.now())
      : visible(item, settings) && eligible(item, Date.now());
    if (slot.rule) {
      if (generation!==this.generation || !sameCalendarScope(scope,this.store.preferences.read())) return "retry";
      const item=find();
      if (!item && this.missing.includes(slot.provider!) && slot.start>Date.now()) return "retry";
      if (!item || !eligibleNow(item,scope)) return "cancel";
    }
    return () => {
      const settings = this.store.preferences.read();
      const item = find();
      if (generation !== this.generation || !settings.calendar || !sameCalendarScope(scope,settings) || !item || !eligibleNow(item,settings)) {
        throw new Error("カレンダーの予定または共有設定が変わったため、送信しませんでした。");
      }
      const {event, start, series, title, end} = item;
      return {event, start, series, title, end};
    };
  }

  async remind() {
    const settings = this.store.preferences.read();
    if (!settings.calendar) return;
    const checks = [this.reservations.check(settings)];
    if (calendarNotificationsEnabled(settings)) checks.push(this.notifyUpcoming());
    for (const result of await Promise.allSettled(checks)) if (result.status === "rejected") throw result.reason;
  }

  private async notifyUpcoming() {
    const generation = this.generation;
    const items = (await this.upcoming()).filter(item => !item.allDay);
    const now = Date.now();
    if (generation !== this.generation || !calendarNotificationsEnabled(this.store.preferences.read())) return;
    for (const [key,end] of this.notified) if (end < now) this.notified.delete(key);
    for (const item of items) {
      const {provider,event,start,end} = item;
      const key = `${provider ?? "mac"}:${event}:${start}`;
      if (start <= now || start > now + 60_000 || this.notified.has(key)) continue;
      if (!calendarNotificationsEnabled(this.store.preferences.read())) return;
      this.notify(calendarReminder(item, {
        settings:()=>this.store.preferences.read(),
        cached:()=>generation===this.generation ? this.events : [],
        refresh:signal=>this.read(undefined,signal,provider ?? "mac"),
      }));
      this.notified.set(key,end);
    }
  }

  requests(materializeMeeting:(id:string)=>void, changed?:(id:string)=>void, recorder?: ConferenceRecorder): Handlers<CalendarRequests> {
    const {library} = this.store;
    return {
      ...calendarJoining({store:this.store, refresh:()=>this.refreshForJoin(), generation:()=>this.generation,
        open:(url, applications)=>this.open(url, applications), recorder, changed}),
      upcoming:async({refresh})=>{
        const items = await this.upcoming(refresh === true);
        const reserved = library.reservations();
        const events=items.map(({event, start, end, title, allDay, response, away, url, provider, calendarPage:page}) => ({
          event, start, end, title, allDay, response, away, provider, host:conferenceURL(url)?.host,
          ...(calendarPage({provider,calendarPage:page}) ? {hasCalendarPage:true} : {}),
          autoRecord:reserved.some(slot => sameOccurrence(slot, {event, start})),
        }));
        return {events,missing:this.missing};
      },
      eventPreview:async slot => {
        const {participants, location = "", description = "", rooms = []} = await this.resolve(slot);
        const place = location.toLocaleLowerCase();
        const names = [...new Set(rooms.map(name=>name.trim()).filter(name=>name && !place.includes(name.toLocaleLowerCase())))];
        return {participants, location, description, ...(names.length ? {rooms:names} : {})};
      },
      openCalendarPage:async target=>{
        const entry="task" in target ? this.store.tasks.calendarSignals.reference(target.agent,target.task) : await this.resolve(target);
        const page=entry && calendarPage(entry);
        if (!page || !await this.open(page,[])) throw new Error("カレンダーで予定を開けませんでした。");
      },
      autoRecord:async({event,start,enabled})=>{
        if (typeof enabled!=="boolean") throw new Error("自動録音の指定を確認してください。");
        if (enabled) {
          const items = await this.upcoming(true);
          const item = items.find(entry=>!entry.allDay && sameOccurrence(entry, {event, start}));
          if (start<=Date.now() || !item) {
            throw new Error("開始前の予定を選択してください。");
          }
          library.reserve(item,true);
        } else library.reserve({event,start},false);
      },
      eventMeeting:async({id,event,start})=>{
        const item = await this.resolve({event, start});
        if (id !== undefined) materializeMeeting(id);
        const linked = library.link(item,id);
        changed?.(linked);
        return linked;
      },
      linkedAttendees:({id,event,start})=>{ this.store.requireMeeting(id); return library.attendees(id,{event,start}); },
      unlinkEvent:({id})=>{ this.store.requireMeeting(id); library.unlink(id); changed?.(id); },
    };
  }
}
