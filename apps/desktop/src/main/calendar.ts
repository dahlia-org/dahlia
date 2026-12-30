import type { Handlers } from "../contract/request";
import { participantFields } from "../contract/calendar-attendees";
import type { CalendarEntry, CalendarFilter, CalendarLoad, CalendarRange, CalendarRequests, EventInfo, Occurrence, PreparationEvent } from "../contract/calendar";
import { sameOccurrence } from "../contract/calendar";
import { calendarNotificationsEnabled } from "../contract/meeting-notification";
import { calendarLookback, matchesCalendarEvent, waitingForEnd, type PendingOccurrence, type SignalSnapshot } from "../contract/calendar-signals";
import { includesCalendar, sameCalendarScope, type CalendarProvider } from "../contract/calendar-selection";
import { CalendarChangedError, type AppleCalendarWriter } from "../platform/calendar-writer";
import { conferenceURL } from "../platform/conference";
import { calendarPage } from "../platform/calendar-page";
import type { Store } from "../storage/store";
import { calendarJoining, type ConferenceRecorder } from "./calendar-joining";
import { CalendarReservations } from "./calendar-reservations";
import { prepareChange } from "./calendar-actions/changes";
import { busyIntervals, eventDetail } from "./calendar-actions/query";
import { visible } from "./calendar-visibility";
import { calendarReminder, type CalendarReminder } from "./calendar-reminder";

function eligible(item: CalendarEntry, now: number) {
  return !item.allDay && !item.away && item.response !== "declined" && item.start > now && item.start <= now + 86400000;
}

export class Calendar {
  private events:CalendarEntry[] = [];
  private signalLoad?:CalendarLoad & {observedAt:number;until:number};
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
    this.signalLoad=undefined;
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

  async recoverOccurrence(slot:Occurrence) {
    // A journal entry may outlive the upcoming-events window.
    const generation=this.generation;
    const {entries}=await this.read({from:slot.start-60000,to:slot.start+60000});
    const item=entries.find(entry=>sameOccurrence(entry,slot));
    if (!item || generation!==this.generation) throw new Error("予定が見つかりません。カレンダーを確認してください。");
    return item;
  }

  async resolve(slot: Occurrence) {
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

  async signalSnapshot(extended=false):Promise<SignalSnapshot | undefined> {
    const generation=this.generation;
    const scope=this.store.preferences.read();
    if (!scope.calendar) return;
    const observedAt=Date.now();
    let load=extended ? this.signalLoad : undefined;
    if (!extended) await this.upcoming();
    else if (!load || observedAt-load.observedAt>=60000) {
      const until=observedAt+7*86400000;
      const window=await this.read({from:observedAt-calendarLookback,to:until}).catch(()=>undefined);
      if (window && !window.missing.length) load={...window,observedAt,until};
      else {
        // A large lookback can exceed a provider limit. Keep future meetings available,
        // but never use the shorter window to revoke an event or establish an invitation baseline.
        const upcoming=await this.read().catch(error=>{if (!window) throw error;});
        const missing=window?.missing ?? (["mac","google"] as const).filter(id=>includesCalendar(scope.calendarSource,id));
        const entries=window?.entries.slice() ?? [];
        const identity=(item:CalendarEntry)=>JSON.stringify([item.provider ?? "mac",item.event,item.start]);
        const seen=new Set(entries.map(identity));
        for (const item of upcoming?.entries ?? []) {
          if (missing.includes(item.provider ?? "mac") && !seen.has(identity(item))) entries.push(item);
        }
        entries.sort((a,b)=>a.start-b.start || a.end-b.end);
        load={entries,missing,observedAt,until};
      }
    }
    if (generation!==this.generation || !sameCalendarScope(scope,this.store.preferences.read())) return;
    if (load) this.signalLoad=load;
    const entries=load?.entries ?? this.events;
    const now=Date.now();
    const preparations=entries.filter(item=>eligible(item,now) && visible(item,scope)).map(({event,start,series})=>({event,start,series}));
    return {preparations,missing:load?.missing ?? this.missing,observedAt:load?.observedAt,until:load?.until,
      entries:entries.map(({event,start,series,title,end,response,provider,allDay,calendarPage,participation,away,participants,participantNames,attendees,[participantFields]:fields})=>
        ({event,start,series,title,end,response,provider,allDay,calendarPage,participation,away,participants,participantNames,attendees,[participantFields]:fields}))};
  }

  async recheckPreparation(slot:PendingOccurrence):Promise<(() => PreparationEvent) | "retry" | "cancel"> {
    const generation = this.generation;
    const scope=this.store.preferences.read();
    const load=slot.rule?.eventAt ? await this.read({from:slot.start-60000,to:slot.start+60000},undefined,slot.provider) : undefined;
    if (!load) await this.upcoming(true);
    const find = () => (load?.entries ?? this.events).find(entry => sameOccurrence(entry, slot) && entry.series === slot.series &&
      (!slot.provider || (entry.provider ?? "mac")===slot.provider));
    const eligibleNow = (item:CalendarEntry,settings:CalendarFilter) => slot.rule ? matchesCalendarEvent(item,slot.rule,Date.now(),slot.since)
      : visible(item, settings) && eligible(item, Date.now());
    if (slot.rule) {
      if (generation!==this.generation || !sameCalendarScope(scope,this.store.preferences.read())) return "retry";
      const item=find();
      if (!item && (load?.missing ?? this.missing).includes(slot.provider!)) return "retry";
      if (item && waitingForEnd(item,slot.rule,Date.now())) return "retry";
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

  requests(materializeMeeting:(id:string)=>void, changed?:(id:string)=>void, recorder?: ConferenceRecorder, writer?:AppleCalendarWriter): Handlers<CalendarRequests> {
    const {library} = this.store;
    return {
      ...calendarJoining({store:this.store, refresh:()=>this.refreshForJoin(), generation:()=>this.generation,
        open:(url, applications)=>this.open(url, applications), recorder, changed}),
      upcoming:async({refresh})=>{
        const items = await this.upcoming(refresh === true);
        const reserved = library.reservations();
        const events=items.map(({event, start, end, title, allDay, response, participation, canRespond, away, url, provider, calendarPage:page}) => ({
          event, start, end, title, allDay, response, participation, canRespond, away, provider, host:conferenceURL(url)?.host,
          ...(calendarPage({provider,calendarPage:page}) ? {hasCalendarPage:true} : {}),
          autoRecord:reserved.some(slot => sameOccurrence(slot, {event, start})),
        }));
        if (this.missing.length || this.events.length<2) return {events,missing:this.missing};
        const busy=busyIntervals(this.events,{from:Date.now(),to:Infinity});
        const gaps=busy.slice(1).flatMap(({start},index)=>{
          const end=busy[index]!.end;
          return start-end>=60_000 && new Date(end).toDateString()===new Date(start).toDateString()
            ? [{start:end,end:start}] : [];
        });
        return {events,missing:this.missing,gaps};
      },
      respondEvent:async target=>{
        const source=this.conversationSource(writer);
        const item=await this.resolve(target);
        const unavailable="この招待には返信できません。カレンダーで確認してください。";
        if (!source?.apple || item.provider!=="mac" || !item.canRespond || item.participation!=="invitee" ||
            item.response!==target.expected || item.response===target.response || item.title!==target.title || item.end!==target.end) {
          throw new Error(unavailable);
        }
        const validate=()=>{
          if (!source.current() || item.end<=Date.now()) throw new Error(unavailable);
        };
        const detail=eventDetail("mac",item);
        let committing=false;
        try {
          const change=await prepareChange(source,"calendar_event_respond",{
            provider:"mac",calendar_id:detail.calendarID,event_id:detail.eventID,
            event_start:new Date(item.start).toISOString(),response:target.response,
          },AbortSignal.timeout(30000),validate);
          const {review}=change;
          if (review.action!=="respond" || review.current.response!==detail.response ||
              review.current.title!==detail.title || review.current.end!==item.end) throw new Error(unavailable);
          committing=true;
          await change.commit();
        } catch (error) {
          console.error("calendar-response",committing ? "commit" : "prepare",
            error instanceof CalendarChangedError ? "changed" : error instanceof DOMException ? error.code : "failed");
          if (error instanceof CalendarChangedError) {
            throw new Error("予定が変更されたため返信しませんでした。更新して再度お試しください。");
          }
          if (!committing) throw new Error(unavailable);
          throw new Error("出欠の返信を確認できませんでした。予定を更新して確認してください。");
        }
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
        this.refreshed=0;
      },
      autoRecord:async({event,start,enabled})=>{
        if (typeof enabled!=="boolean") throw new Error("自動録音の指定を確認してください。");
        if (!enabled) {
          library.reserve({event,start},false);
          library.cancelPendingReservation({event,start});
          return;
        }
        await library.reserveAfterRefresh({event,start},async()=>{
          const items = await this.upcoming(true);
          const item = items.find(entry=>!entry.allDay && sameOccurrence(entry, {event, start}));
          if (start<=Date.now() || !item) {
            throw new Error("開始前の予定を選択してください。");
          }
          return item;
        });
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
