import { BrowserView, BrowserWindow } from "electrobun/bun";
import type { PanelAPI } from "../contract/api";
import type { Appearance } from "../contract/appearance";
import type { RecordingSetupRequests } from "../contract/media";
import type { RecordingStart } from "../contract/recording-preferences";
import type { Handlers } from "../contract/request";
import type { Meetings } from "./meetings";
import type { MeetingErrors } from "./meeting-errors";
import { recordingControls } from "./recording-requests";
import { revealWindow } from "./reveal-window";

export function recordingPanel(meetings: Meetings, errors: MeetingErrors, showMeeting: (id?: string, start?: RecordingStart) => void,
  appearance: () => Appearance, setup: Handlers<RecordingSetupRequests>) {
  let panel: {view:BrowserWindow; refresh:()=>void} | undefined;
  function show() {
    if (panel) return revealWindow(panel.view);
    const rpc = BrowserView.defineRPC<PanelAPI>({handlers:{requests:{
      appearance,
      active: () => {
        const job = meetings.active;
        return job ? {...job, errors: errors.forPanel(job)} : null;
      },
      dismissMeetingError: input => errors.dismissFromPanel(meetings.active, input),
      showMeeting:({start})=>showMeeting(meetings.active?.meeting,!meetings.active && start),
      ...setup,
      ...recordingControls(meetings),
      photograph:({recording})=>{
        const job = meetings.active;
        if (job?.phase!=="recording" || job.recording!==recording) throw new Error("録音は終了しました。");
        return meetings.capture(job.meeting);
      },
    }}});
    const view = new BrowserWindow({title:"Dahlia · 録音", titleBarStyle:"hiddenInset", frame:{x:80,y:80,width:390,height:230},
      url:"views://main/panel.html",navigationRules:JSON.stringify(["^*","views://main/panel.html"]),rpc});
    panel = {view,refresh:()=>rpc.send.recordingSetupChanged({})};
    view.on("close",()=>{ if (panel?.view===view) panel=undefined; });
    view.setAlwaysOnTop(true);
  }
  function preferencesChanged() {
    try { panel?.refresh(); } catch { console.warn("Recording panel refresh unavailable"); }
  }
  return {show,close:()=>panel?.view.close(),preferencesChanged};
}
