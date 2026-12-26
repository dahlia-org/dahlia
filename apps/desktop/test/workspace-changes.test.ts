import { expect, test } from "bun:test";
import { workspaceChanges } from "../src/main/workspace-changes";

function observe(failures:string[] = [], syncNotices?:()=>void) {
  const events:string[] = [];
  function record(name:string) {
    events.push(name);
    if (failures.includes(name)) throw new Error("unavailable");
  }
  const changes = workspaceChanges({
    recordingPhase:()=>record("phase"), checkCaptureConsent:()=>record("consent"),
    refreshImages:preferences=>record(preferences ? "reconcile" : "images"),
    syncNotices:syncNotices ?? (()=>record("notices")), recheckTurns:()=>record("turns"),
    refreshDelegations:()=>record("delegations"), refreshDispatch:()=>record("dispatch"),
    refreshWaits:()=>record("waits"), recheckIntake:()=>record("intake"),
    syncCanvas:()=>record("canvas"), wakeOutboxes:()=>record("outboxes"),
    chatWindows:change=>record(change.kind==="meeting" ? `chat:${change.id}` : "chat"),
    canvasWindows:id=>record(`canvas:${id}`), agentViews:()=>record("views"),
    interruptReview:()=>record("review"), mainWindow:change=>record(`window:${change.kind}`),
    refreshTray:()=>record("tray"), syncCallMonitor:()=>record("activity"),
  });
  return {...changes,events};
}

test("failed recording observers do not prevent independent updates",()=>{
  const {changed,events} = observe(["phase","notices","delegations","outboxes","review","tray"]);
  changed({kind:"recordingStatus",id:"meeting"});
  expect(events).toEqual(["phase","notices","turns","delegations","dispatch","waits","intake","outboxes","chat","window:recordingStatus","review","tray","activity"]);
});

test("an asynchronous notice failure does not delay or reject recording updates",async()=>{
  const notice = Promise.withResolvers<void>();
  const {changed,events} = observe([],()=>notice.promise);
  changed({kind:"recordingStatus",id:"meeting"});
  expect(events).toEqual(["phase","turns","delegations","dispatch","waits","intake","outboxes","chat","window:recordingStatus","review","tray","activity"]);
  notice.reject(new Error("notice unavailable"));
  await Bun.sleep(0);
});

test("image pipeline output reaches consumers without feeding the pipeline again",()=>{
  const {changed,imageChanged,events} = observe();
  changed({kind:"content",id:"meeting"});
  imageChanged("meeting");
  expect(events).toEqual(["images","outboxes","chat","window:content","outboxes","chat","window:content"]);
  events.length=0;
  changed({kind:"preferences",providerAccounts:true});
  expect(events.slice(0,2)).toEqual(["consent","reconcile"]);
});

test("a failed meeting window does not drop sibling or batch updates",()=>{
  const {changed,events} = observe(["images","chat:first"]);
  changed({kind:"meetings",ids:["first","second"]});
  expect(events.slice(-5)).toEqual(["chat:first","canvas:first","chat:second","canvas:second","window:meetings"]);
});

test("task and status updates wake only the relevant queues in order",()=>{
  const {changed,events}=observe();
  changed({kind:"tasks"});
  expect(events).toEqual(["waits","intake","outboxes","chat","window:tasks"]);
  events.length=0;
  changed({kind:"status",id:"meeting"});
  expect(events).toEqual(["delegations","dispatch","intake","outboxes","chat","window:status","review","tray","activity"]);
});

test("failed consent checks do not prevent reconciliation and later consumers",()=>{
  const {changed,events}=observe(["consent","reconcile"]);
  changed({kind:"preferences",providerAccounts:true});
  expect(events).toEqual(["consent","reconcile","notices","turns","delegations","dispatch","waits","intake","canvas","outboxes","chat","window:preferences"]);
});
