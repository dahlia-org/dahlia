import type { RecordingSetup } from "../contract/recording-preferences";
import type { Store } from "../storage/store";
import { conferenceActions, type ConferenceRecorder } from "./calendar-joining";
import type { NoticeSelection } from "./meeting-notices";
import type { Meetings } from "./meetings";

type Services = {
  store: Pick<Store,"library"|"preferences"|"requireMeeting">;
  recorder: ConferenceRecorder;
  open: (url:string,applications:string[])=>Promise<boolean>;
  changed: (id:string)=>void;
  meetings: Pick<Meetings,"record">;
  show: (id?:string,start?:RecordingSetup)=>void;
};

export function meetingNoticeActions(services:Services) {
  const {store,recorder,meetings,changed,show} = services;
  const conference = conferenceActions(services);
  return async ({source,action,setup,plan,signal,check}: NoticeSelection) => {
    if (source.kind === "call") {
      if (action !== "record") throw new Error("Unexpected call action");
      check();
      recorder.ready();
      show(undefined,setup);
      return;
    }
    const item = await source.refresh(signal);
    check();
    if (source.host) {
      if (action === "join") return conference.join(item,source.host);
      if (action !== "joinAndRecord") throw new Error("Unexpected conference action");
      const id = conference.joinAndRecord(item,{event:item.event,start:item.start,host:source.host,plan});
      show(id);
      return;
    }
    if (action !== "record" && action !== "open") throw new Error("Unexpected meeting action");
    if (action === "record") recorder.ready();
    const id = store.library.link(item);
    if (action === "record") meetings.record(id,{occurrence:{event:item.event,start:item.start}});
    changed(id);
    show(id);
  };
}
