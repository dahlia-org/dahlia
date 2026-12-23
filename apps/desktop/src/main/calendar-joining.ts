import { canJoinAndRecord, sameOccurrence, type CalendarEntry, type CalendarRequests, type ConferenceTarget } from "../contract/calendar";
import { sameCalendarScope } from "../contract/calendar-selection";
import { meetingLinkApplications } from "../contract/meeting-links";
import { joinPlan } from "../contract/recording-preferences";
import type { Handlers } from "../contract/request";
import { conferenceURL } from "../platform/conference";
import type { MeetingWindowSearch } from "../platform/meeting-links";
import type { Store } from "../storage/store";
import type { MeetingLaunch } from "./meetings";

export type ConferenceRecorder = {
  ready: () => void;
  start: (id: string, launch: MeetingLaunch) => void;
  follow: (url: string, applications: string[]) => MeetingWindowSearch;
};

type Services = {
  store: Pick<Store,"library"|"preferences"|"requireMeeting">;
  refresh: () => Promise<CalendarEntry[]>;
  generation: () => number;
  open: (url: string, applications: string[]) => boolean | Promise<boolean>;
  recorder?: ConferenceRecorder;
  changed?: (id: string) => void;
};
type Requests = Pick<CalendarRequests, "joinEvent" | "openEvent" | "joinAndRecord">;
const missing = "予定が見つかりません。カレンダーを確認してください。";
const unavailable = "リンクを開けませんでした。";

export function calendarJoining({store, refresh, generation, ...services}: Services): Handlers<Requests> {
  const conference = conferenceActions({store,...services});
  function linked(id: string) {
    store.requireMeeting(id);
    const {event} = store.library.metadata(id);
    if (!event) throw new Error(missing);
    return event;
  }

  async function withConference<Result>(target: ConferenceTarget, id: string | undefined, perform: (item: CalendarEntry) => Result | Promise<Result>): Promise<Result> {
    const scope = store.preferences.read();
    const revision = generation();
    if (!scope.calendar || id !== undefined && !sameOccurrence(linked(id), target)) throw new Error(missing);
    if (!target.host || typeof target.host !== "string") throw new Error(unavailable);
    const events = await refresh();
    const settings = store.preferences.read();
    const item = events.find(entry => sameOccurrence(entry, target));
    if (generation() !== revision || !sameCalendarScope(scope, settings) || !item || item.end <= Date.now()
      || id !== undefined && !sameOccurrence(linked(id), item)) throw new Error(missing);
    return perform(item);
  }

  return {
    joinEvent: target => withConference(target, undefined, item => conference.join(item,target.host)),
    openEvent: async ({id, target}) => {
      const {event, start, url} = linked(id);
      const destination = target ?? {event,start,host:conferenceURL(url)?.host ?? ""};
      await withConference(destination,id,item => conference.join(item,destination.host));
    },
    joinAndRecord: target => withConference(target, target.id, item => conference.joinAndRecord(item,target)),
  };
}

export function conferenceActions({store,open,recorder,changed}: Omit<Services,"refresh"|"generation">) {
  function destination(item: CalendarEntry, host: string) {
    const url = conferenceURL(item.url);
    if (!url || url.host !== host) throw new Error(unavailable);
    const applications = meetingLinkApplications(url.hostname,store.preferences.read());
    return {url:url.href, applications, open:async () => {
      if (!await open(url.href,applications)) throw new Error(unavailable);
    }};
  }
  return {
    join: (item: CalendarEntry, host:string) => destination(item,host).open(),
    joinAndRecord(item: CalendarEntry, target: Requests["joinAndRecord"]["params"]) {
      const {url,applications,open} = destination(item,target.host);
      if (!recorder || !sameOccurrence(item,target) || !canJoinAndRecord({host:target.host, allDay:item.allDay})) throw new Error(missing);
      const plan = joinPlan(store.preferences.read());
      if (target.plan?.capture !== plan.capture || target.plan.liveCanvas !== plan.liveCanvas || !!target.plan.analyzeCaptures!==plan.analyzeCaptures) {
        throw new Error("撮影またはライブ Canvas の設定が変わりました。内容を確認してから参加してください。");
      }
      recorder.ready();
      const meeting = target.id ?? store.library.link(item);
      if (store.library.metadata(meeting).trashed) throw new Error("会議を復元してから録音してください。");
      recorder.start(meeting, {occurrence:{event:item.event, start:item.start}, open, follow:recorder.follow(url, applications)});
      changed?.(meeting);
      return meeting;
    },
  };
}
