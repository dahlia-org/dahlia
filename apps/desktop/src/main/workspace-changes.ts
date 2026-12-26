import type { WorkspaceChange } from "../contract/workspace";
import { notifyObserver } from "./notify-observer";
import { assistantUpdates, imageUpdates, recordingUpdates } from "./workspace-updates";

type Change = (change:WorkspaceChange)=>void;
type Observers = {
  recordingPhase:()=>void;
  checkCaptureConsent:()=>void;
  refreshImages:(preferences:boolean)=>void;
  syncNotices:()=>void;
  recheckTurns:()=>void;
  refreshDelegations:()=>void;
  refreshDispatch:()=>void;
  refreshWaits:()=>void;
  recheckIntake:()=>void;
  syncCanvas:()=>void;
  wakeOutboxes:Change;
  chatWindows:Change;
  canvasWindows:(id:string)=>void;
  agentViews:(id:string)=>void;
  interruptReview:(id?:string)=>void;
  mainWindow:Change;
  refreshTray:()=>void;
  syncCallMonitor:()=>void;
};

export function workspaceChanges(observers:Observers) {
  function publish(change:WorkspaceChange) {
    notifyObserver("Outboxes",()=>observers.wakeOutboxes(change));
    if (change.kind === "meetings") {
      for (const id of change.ids) {
        notifyObserver("Chat windows",()=>observers.chatWindows({kind:"meeting",id}));
        notifyObserver("Canvas windows",()=>observers.canvasWindows(id));
      }
    } else notifyObserver("Chat windows",()=>observers.chatWindows(change));
    if (change.kind === "agents") {
      notifyObserver("Review",()=>observers.interruptReview(change.id));
      const id = change.id;
      if (id) notifyObserver("Agent views",()=>observers.agentViews(id));
    }
    if (change.kind === "conversation") notifyObserver("Review",()=>observers.interruptReview(change.target.id));
    if (change.kind === "canvas" || change.kind === "meeting") notifyObserver("Canvas windows",()=>observers.canvasWindows(change.id));
    notifyObserver("Main window",()=>observers.mainWindow(change));
  }

  function changed(change:WorkspaceChange) {
    const recording = recordingUpdates(change);
    const images = imageUpdates(change);
    const assistant = assistantUpdates(change);
    if (recording.phase) notifyObserver("Recording phase",observers.recordingPhase);
    if (images.checkConsent) notifyObserver("Capture consent",observers.checkCaptureConsent);
    if (images.refresh) notifyObserver("Images",()=>observers.refreshImages(images.preferences));
    if (recording.notices) notifyObserver("Notices",observers.syncNotices);
    if (assistant.turns) notifyObserver("Agent turns",observers.recheckTurns);
    if (assistant.dispatch) {
      notifyObserver("Delegations",observers.refreshDelegations);
      notifyObserver("Thread dispatch",observers.refreshDispatch);
    }
    if (assistant.waits) notifyObserver("Worker waits",observers.refreshWaits);
    if (assistant.intake) notifyObserver("Intake",observers.recheckIntake);
    if (change.kind === "preferences") notifyObserver("Live canvas",observers.syncCanvas);
    publish(change);
    if (recording.activity===undefined) return;
    notifyObserver("Review",()=>observers.interruptReview(recording.activity));
    notifyObserver("Tray",observers.refreshTray);
    notifyObserver("Meeting activity",observers.syncCallMonitor);
  }

  return {changed, imageChanged:(id:string)=>publish({kind:"content",id})};
}
