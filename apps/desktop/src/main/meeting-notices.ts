import { callNotificationsEnabled, type MeetingNotice, type MeetingNoticeAction } from "../contract/meeting-notification";
import type { Preferences } from "../contract/preferences";
import { joinPlan, requireRecordingSetup, type JoinPlan, type RecordingSetup } from "../contract/recording-preferences";
import { meetingNotice, type MeetingSignal } from "./meeting-notice-content";
import type { ShellLanguage } from "./shell-language";

type Ticket = {source:MeetingSignal; expires:number};
export type NoticeSelection = {
  source:MeetingSignal; action:Exclude<MeetingNoticeAction,"dismiss">; setup:RecordingSetup; plan:JoinPlan;
  signal:AbortSignal; check:()=>void;
};
type Services = {
  settings:()=>Preferences;
  busy:()=>boolean;
  shell:ShellLanguage;
  system:(body:string)=>void;
  present:(notice:MeetingNotice, signal:AbortSignal)=>Promise<MeetingNoticeAction>;
  perform:(selection:NoticeSelection)=>Promise<void>;
};

export class MeetingNotices {
  private pending = new Map<string,Ticket>();
  private active?:{ticket:Ticket; controller:AbortController; recordingOffered:boolean};
  private closed = false;

  constructor(private services:Services) {}

  enqueue(source:MeetingSignal) {
    if (this.closed) return;
    const expires = source.kind === "call" ? Date.now()+60_000 : Math.min(source.end, source.start+60_000);
    const ticket = {source,expires};
    if (!this.valid(ticket)) return;
    if (this.services.settings().notificationPresentation === "systemNotification") return this.fallback(source);
    if (this.active?.ticket.source.key === source.key && !this.active.controller.signal.aborted) return;
    this.pending.set(source.key,ticket);
    this.advance();
  }

  sync() {
    if (!this.pending.size && !this.active) return;
    const popup = this.services.settings().notificationPresentation === "prominentPopup";
    for (const [key,ticket] of this.pending) if (!popup || !this.valid(ticket)) this.pending.delete(key);
    if (this.active && (!popup || !this.valid(this.active.ticket) || this.active.recordingOffered && this.services.busy())) {
      this.active.controller.abort();
    }
  }

  clearCall() {
    this.pending.delete("call");
    if (this.active?.ticket.source.kind === "call") this.active.controller.abort();
  }

  shutdown() {
    this.closed = true;
    this.pending.clear();
    this.active?.controller.abort();
  }

  private valid({source,expires}:Ticket) {
    return !this.closed && Date.now() < expires && (source.kind === "call"
      ? callNotificationsEnabled(this.services.settings()) && !this.services.busy() : source.current());
  }

  private fallback(source:MeetingSignal) {
    this.services.system(this.services.shell.text(source.kind === "call" ? "通話を検知しました。メニューバーから録音できます。" : "まもなく会議が始まります。"));
  }

  private advance() {
    if (this.closed || this.active) return;
    for (const [key,ticket] of this.pending) {
      this.pending.delete(key);
      if (!this.valid(ticket)) continue;
      const controller = new AbortController();
      const recordingOffered = !this.services.busy();
      this.active = {ticket,controller,recordingOffered};
      const timeout = setTimeout(()=>controller.abort(), ticket.expires-Date.now());
      void this.display(ticket,controller.signal,recordingOffered).finally(()=>{
        clearTimeout(timeout);
        this.active = undefined;
        this.advance();
      });
      break;
    }
  }

  private async display(ticket:Ticket, signal:AbortSignal, recordingOffered:boolean) {
    const {source} = ticket;
    const {settings,shell,present,perform,system,busy} = this.services;
    const {notice,setup,plan} = meetingNotice(source,settings(),!recordingOffered,shell);
    let action:MeetingNoticeAction;
    try {
      action = await present(notice,signal);
      if (!notice.actions.some(option=>option.action===action)) throw new Error("Unexpected notification action");
    } catch {
      if (!signal.aborted && this.valid(ticket)) this.fallback(source);
      return;
    }
    if (signal.aborted || action === "dismiss") return;
    const check = () => {
      signal.throwIfAborted();
      const current = settings();
      if (!this.valid(ticket) || current.notificationPresentation !== "prominentPopup") throw new Error("Notification expired");
      if (action === "record" || action === "joinAndRecord") {
        if (busy() || action === "joinAndRecord" && plan.capture !== joinPlan(current).capture) throw new Error("Recording unavailable");
        requireRecordingSetup(current,setup);
      }
    };
    try {
      check();
      await perform({source,action,setup,plan,signal,check});
    } catch {
      if (!signal.aborted) system(shell.text("操作できませんでした。会議の状態をご確認ください。"));
    }
  }
}
