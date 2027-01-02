import { libraryPages } from "./library-pages";
import { modelCatalog } from "../contract/model-visibility";
import Electrobun, { ApplicationMenu, BrowserView, BrowserWindow, Screen, Updater, Utils } from "electrobun/bun";
import { homedir } from "node:os";
import { resolve } from "node:path";
import type { API } from "../contract/api";
import { notifyObserver } from "./notify-observer";
import { workspaceChanges } from "./workspace-changes";
import { gatewayDestination } from "../contract/setting-navigation";
import { workspaceRequests } from "./workspace";
import { appearanceOf } from "../contract/appearance";
import type { Preferences } from "../contract/preferences";
import { defaultCalendarFilter, type CalendarFilter } from "../contract/calendar";
import { sameCalendarScope, withoutGoogle } from "../contract/calendar-selection";
import { mcpClients, registration } from "../contract/mcp-registration";
import { Media } from "../platform/media";
import { copySummary } from "../platform/export";
import { openInObsidian } from "../platform/summary-file";
import { withDataDirectory } from "../storage/directory";
import { storageBytes } from "../platform/storage-usage";
import { storageUsage } from "./storage-usage";
import { databaseName, Store } from "../storage/store";
import { PrototypeDatabaseError } from "../storage/schema";
import { ProviderConnection } from "../storage/provider-connection";
import { Meetings } from "./meetings";
import { LiveCanvas } from "./live-canvas";
import { Images } from "./images";
import { libraryRequests } from "./library";
import { rankingRequests } from "./search-benchmark";
import { dictionaryRequests } from "./search-dictionaries";
import { SearchDictionaries } from "../platform/search-dictionaries";
import { loginSummaryDrive } from "../platform/summary-drive";
import { localFileSaves, summaryDriveJobs, driveShutdown, summaryReferences } from "./summary-export";
import { exportRequests, fileTransport } from "./export-requests";
import { Assistant } from "./assistant";
import { ChatOutboxes } from "./chat-outboxes";
import { ChatDrafts } from "./chat-drafts";
import { chatWindows } from "./chat-windows";
import { preferenceRequests } from "./preferences";
import { reviewTriageRequests } from "./review-triage";
import { Automation, taskAvailability } from "./automation";
import { browserLogin, ManagedPi } from "../platform/pi";
import { storageLocations } from "./storage-locations";
import { Calendar } from "./calendar";
import type { ConferenceRecorder } from "./calendar-joining";
import { MeetingNotices } from "./meeting-notices";
import { meetingNoticeActions } from "./meeting-notice-actions";
import { nativeMeetingNotice } from "../platform/meeting-notice";
import { calendarDirectory } from "./calendar-directory";
import { calendarReader } from "./calendar-reader";
import { meetingApplications } from "../platform/meeting-links";
import { googleCalendars, macCalendars } from "../platform/calendar";
import { openCalendarApplication } from "../platform/calendar-page";
import { floatingCaptions } from "../platform/floating-captions";
import { appleCalendarWriter } from "../platform/calendar-writer";
import { GoogleAccount, googleKeychain } from "../platform/google";
import { backupRequests } from "./backups";
import { listenLocal } from "../platform/local-socket";
import { localMCP } from "./local-mcp";
import { recordingTray } from "./tray";
import { applicationMenu } from "./application-menu";
import { prototypeDatabaseRecovery, shellLanguage } from "./shell-language";
import { revealWindow } from "./reveal-window";
import { mainWindowFrame } from "./main-window-frame";
import { MeetingErrors } from "./meeting-errors";
import { recordingRequests, recordingSetupRequests } from "./recording-requests";
import type { RecordingStart } from "../contract/recording-preferences";
import { deviceRequests, microphoneRequests } from "./device-requests";
import { microphoneTests } from "./microphone-tests";
import { diagnosticLog } from "./diagnostic-log";
import { diagnosticFile } from "../platform/diagnostic-file";
import { audioUsageMonitor } from "./audio-usage";
import { observeAudioUsage } from "../platform/audio-activity";
import { testMicrophone } from "../platform/microphone-test";
import { SpeechDirectory } from "./speech-directory";
import { canvasWindows } from "./canvas";
import { canvasMeeting } from "../contract/canvas-link";
import { agentViews } from "./agent-views";
import { parseAgentLink } from "../contract/agent-link";
import { agentLinks } from "./agent-links";
import { agentPackages } from "./agent-packages";
import { trashAgentHome } from "../platform/agent-trash";
import { decodePackage } from "../platform/agent-archive";
import { downloadBot } from "../platform/bot-download";
import { canvasImages } from "./canvas-image";
import { CallMonitor } from "./call-monitor";
import { appUpdates } from "./updates";
import { configureWindowControls } from "../platform/window-controls";
import { sparkle } from "../platform/updates";
import { IntakeCoordinator } from "./intake/coordinator";
import { GenerationSlots } from "./generation-slots";
import { chatFileGrants } from "../storage/chat-file-grants";
import { nativeChatFiles } from "../platform/chat-files";
import { chatFileAccess } from "./chat-file-access";
import { modelKeys, piSecrets } from "../platform/pi-secrets";
import { piLaunchStore } from "../storage/pi-launch";
import { piLaunch } from "./pi-launch";
import { changesModelCredential, connections } from "./connections";
import { pluginDownloader } from "../platform/plugin-download";
import { chatPlugins } from "./chat-plugins";
import { webAccess } from "./web-access";
import { webPackageManager } from "../platform/web-package";
import { webNode, webWorker } from "../platform/web-worker";
import { webSettingsStore } from "../storage/web-settings";

const {changed,imageChanged}:ReturnType<typeof workspaceChanges> = workspaceChanges({
  recordingPhase:()=>localLog.phase(meetings.active?.phase),
  checkCaptureConsent:()=>{
    if (!store.preferences.checkImageConnection(provider.connectionId)) return;
    meetings.captureSharing(false);
  },
  refreshImages:preferences=>images.refresh(preferences),
  syncNotices:()=>notices.sync(),
  recheckTurns:()=>assistant.agentTurns.recheck(),
  refreshDelegations:()=>assistant.delegations.refresh(),
  refreshDispatch:()=>assistant.dispatch.refresh(),
  refreshWaits:()=>assistant.workerWaits.refresh(),
  recheckIntake:()=>intake.recheck(),
  syncCanvas:()=>liveCanvas.sync(),
  wakeOutboxes:change=>outboxes.wake(change),
  chatWindows:change=>chats.notify(change),
  canvasWindows:id=>canvases.changed(id),
  agentViews:id=>views.changed(id),
  interruptReview:id=>automation.interruptReview(id),
  mainWindow:change=>{ pages.invalidate(change.kind); return rpc.send.changed(change); },
  refreshTray:()=>tray.refresh(),
  syncCallMonitor:()=>callMonitor.sync(meetings.active,store.preferences.read()),
});
const nativeHelper = resolve("DahliaNative");
const profile = process.env.DAHLIA_DEV_SESSION ? process.env.DAHLIA_DEV_PROFILE ?? "" : undefined;
const {root,store,provider,launch,registry} = withDataDirectory(homedir(), root => {
  const connection=new ProviderConnection(resolve(root,"providers","pi"));
  const launch = piLaunch(piLaunchStore(root), piSecrets(root));
  let store: Store;
  try {
    store = new Store(root,connection.id,homedir());
  } catch (error) {
    if (error instanceof PrototypeDatabaseError) {
      const message = prototypeDatabaseRecovery(profile);
      if (profile === undefined) void Utils.showMessageBox({type:"warning",title:"Dahlia Bun",message});
      else console.error(message);
    }
    throw error;
  }
  const registry=connections(root,resolve("../Resources/dahlia"),Utils.openExternal);
  const provider=new ManagedPi(resolve("bun"),resolve("../Resources/pi"),root,new GenerationSlots(),launch,modelKeys(nativeHelper,profile),
    ()=>changed({kind:"preferences",providerAccounts:true}),connection,registry);
  return {root,store,provider,launch,registry};
}, profile);
const pages = libraryPages(store, token=>rpc.send.libraryDirty({token}));
const references = summaryReferences(store);
const plugins = chatPlugins(store.plugins, pluginDownloader(resolve("bun"), launch.registry), () => changed({kind:"plugins"}));
const webDirectory = resolve(root,"providers/web-access");
const web = webAccess({
  settings:webSettingsStore(webDirectory), packages:webPackageManager(resolve("bun"),webDirectory,launch.registry), node:webNode,
  open:webWorker({bun:resolve("bun"),client:()=>provider.webClient(),profile:resolve("../Resources/pi/web-access.sb"),directory:webDirectory}),
});
const chatFiles = chatFileAccess({
  storage: chatFileGrants(root), perform: nativeChatFiles(nativeHelper, homedir()),
  choose: async working => (await Utils.openFileDialog({canChooseFiles: !working, canChooseDirectory: true, allowsMultipleSelection: false}))[0],
});
const localLog = diagnosticLog(diagnosticFile(root), Utils.clipboardWriteText);
const audioUsage = audioUsageMonitor((signal, receive) => observeAudioUsage(nativeHelper, signal, receive));
const dictionaries = dictionaryRequests({
  index: store.searchIndex, files: new SearchDictionaries(root, resolve("DahliaSearch")),
  choose: async () => (await Utils.openFileDialog({canChooseFiles: true, canChooseDirectory: false,
    allowsMultipleSelection: false, allowedFileTypes: "csv"}))[0],
  show: Utils.showItemInFolder, changed: () => changed({kind: "ranking"}),
});
const meetingApps = meetingApplications(nativeHelper);
const appearance = () => appearanceOf(store.preferences.read());
const shell = shellLanguage(appearance().appLanguage);
let captionSize = appearance().textSize;
const {text} = shell;
const views=agentViews(store.assistant,nativeHelper,appearance,text);
const links=agentLinks({
  requireAgent:id=>store.assistant.agent(id),showFile:views.requests.showAgentView,
  notify:()=>{revealWindow(window);rpc.send.agentChatPending({});},
});
const canvases = canvasWindows(store, appearance, views.requests.openViewLink);
Electrobun.events.on("open-url", async event=>{
  const target=parseAgentLink(event.data.url);
  if (target) {
    try { await links.open(target); }
    catch { void Utils.showMessageBox({type:"warning",title:"Dahlia Bun",message:text("Bot のリンクを開けませんでした。")}); }
    return;
  }
  const id=canvasMeeting(event.data.url);
  if (!id) return;
  try { canvases.show(id); }
  catch { void Utils.showMessageBox({type:"warning",title:"Dahlia Canvas",message:text("会議が見つかりません。")}); }
});
const media = new Media(nativeHelper);
const fileSaves=localFileSaves();
const driveStop = new AbortController();
const driveFiles = {
  driveSignal:driveStop.signal,
  store, png: (jpeg:Uint8Array) => media.png(jpeg),
  renderMermaid:(source:string):Promise<string|null>=>rpc.request.renderMermaid({source}),
};
const driveJobs = summaryDriveJobs(driveFiles, id => changed({kind:"status",id}));
const driveActivity = driveShutdown(driveJobs,()=>fileSaves.confirmQuit(async()=>{
  revealWindow(window);
  return mainControls.confirmQuit(text("Google Drive に保存中です"),
    text("今終了すると、画像や文字起こしが欠けた文書が残る場合があります。"),
    text("保存を中断して終了"),text("キャンセル"));
}),Utils.quit,driveStop);
const diagnostics = microphoneTests((options,signal,publish)=>testMicrophone(nativeHelper,options,signal,publish),
  ()=>!!meetings.active || updates.status==="restarting");
const speech = new SpeechDirectory(()=>media.speechLocales());
void speech.load();
const microphoneControls = microphoneRequests(media, Utils.openExternal);
const meetingErrors = new MeetingErrors(id => changed({kind:"status", id}), source => localLog.record(`issue:${source}`));
const connectors={...registry,environment:launch.environment};
const assistant: Assistant = new Assistant(store, provider, changed, {
  connections:connectors,
  openMcpPage:Utils.openExternal,
  web:web.session,
  files: chatFiles.session,
  summarySaved: driveJobs.start, errors: meetingErrors, canvasState: id => liveCanvas.state(id), media,
  calendar:()=>calendar.conversationSource(calendarWriter,()=>{
    changed({kind:"calendar"});
    void tray.updateAgenda(store.preferences.read(),true);
  }),
  settings:{runtime:{pluginCount:()=>store.plugins.count(),fileAccess:chatFiles.summary,launch:launch.summary},language:shell.language,refresh:refreshPreferences,meetingApplications:meetingApps.list,open:destination=>{
    revealWindow(window);
    return rpc.request.revealSetting(destination);
  }},
  pendingThreads:target=>outboxes.pendingThreads(target),
  openRelated:address=>chats.requests.openChatWindow(address),
  agentTurnAvailable:()=>!meetings.active && updates.status!=="restarting",
  agentReviewRequested:()=>Utils.showNotification({title:"Dahlia Bun",body:text("Bot の会話に確認待ちの操作があります。")}),
  workerStopped: id => automation.interruptWorker(id),
  startWorker: (origin,agent,runId)=>automation.runRequested(origin,agent,runId),
  workerBlocked: (agent,item)=>automation.waitBlocked(agent,item),
  workerChannel:(origin,agent,item)=>automation.steering.lookup(origin,agent,item),
  delegationAvailability:()=>taskAvailability(meetings.active?.phase,updates.status==="restarting"),
  beforeRemoval: id => {
    requireIdle();
    if (views.hasOpen(id) || chats.hasAgent(id)) throw new Error("この Bot の別ウィンドウを閉じてください。");
    if (outboxes.pendingThreads({id,scope:"agent"}).size) throw new Error("この Bot の送信待ちとスキルの提案を確認してください。");
  },
  trashHome: (path, device, inode) => trashAgentHome(nativeHelper, path, device, inode),
});
const liveCanvas = new LiveCanvas(store,provider,media,id => changed({kind:"canvas", id}),meetingErrors,(id,thread)=>assistant.canvasBusy(id,thread));
const deliveries = setInterval(()=>void liveCanvas.tick(),1000);
const images = new Images(store,media,imageChanged);
const meetings: Meetings = new Meetings(store, media, (id,kind) => changed({kind, id}), {
  errors: meetingErrors,
  stopMicrophoneTest: diagnostics.stop,
  speech,
  displayCaptions: floatingCaptions(nativeHelper,()=>({language:shell.language(),textSize:captionSize})),
  canvas: liveCanvas,
  transcribed: (id, settings) => assistant.afterTranscript(id, settings),
  recordingEventsReady:()=>automation.dispatchRecordings(),
  imageConnection: () => provider.connectionId,
});
const conferenceRecorder:ConferenceRecorder = {
  ready:()=>{ requireIdle(); meetings.requireRecordable(); },
  start:(id,launch)=>meetings.record(id,launch),
  follow:meetingApps.follow,
};
const meetingChanged = (id:string)=>changed({kind:"meeting",id});
async function openConference(url:string,applications:string[]) {
  if (applications.length && await meetingApps.open(url,applications)) return true;
  return Utils.openExternal(url);
}
const notices = new MeetingNotices({
  settings:()=>store.preferences.read(), busy:()=>meetings.busy || updates.status==="restarting", shell,
  system:body=>Utils.showNotification({title:"Dahlia Bun",body}), present:nativeMeetingNotice(nativeHelper),
  perform:meetingNoticeActions({store,meetings,recorder:conferenceRecorder,open:openConference,changed:meetingChanged,show:showMeeting}),
});
const callMonitor = new CallMonitor(nativeHelper,()=>notices.enqueue({kind:"call",key:"call"}),
  recording=>meetings.stop(recording),()=>notices.clearCall());
callMonitor.sync(undefined,store.preferences.read());
const google=new GoogleAccount(undefined,undefined,googleKeychain(profile));
const calendarWriter=appleCalendarWriter(nativeHelper);
const calendar = new Calendar(store,calendarReader(nativeHelper,()=>store.preferences.read(),()=>google.access("calendar")),
  reminder=>notices.enqueue(reminder),openConference,
  item=>{
    requireIdle();
    const id = store.library.link(item);
    changed({kind:"meeting",id});
    meetings.record(id);
    Utils.showNotification({title:"Dahlia Bun",body:text("予定の自動録音を開始しています。メニューバーで停止できます。")});
  },()=>{
    changed({kind:"calendar"});
    Utils.showNotification({title:"Dahlia Bun",body:text("予定の自動録音を見送りました。会議の状態を確認してください。")});
  });
const calendarRequests = calendar.requests(id=>meetings.materializeMeeting(id),meetingChanged,conferenceRecorder,calendarWriter);
const automation = new Automation(store,provider,requested=>taskAvailability(meetings.active?.phase,provider.changingCredential || !requested && assistant.busy || updates.status === "restarting"),id => changed({kind:"agents", id}),
  (body=text("Bot の受信箱に更新があります。"))=>Utils.showNotification({title:"Dahlia Bun",body}),
  (agent, result) => changed({kind:"tasks", agent, result}), calendar,shell.language,{connectors,approvals:assistant.approvals,personal:prompt=>assistant.runPersonalSchedule(prompt)});
const intake=new IntakeCoordinator(store,provider,{
  language:shell.language,
  available:()=>!meetings.active && !assistant.busy && !automation.processing && updates.status!=="restarting",
  changed:(agent,result)=>{
    changed({kind:"tasks",agent,result});
    if (result) Utils.showNotification({title:"Dahlia Bun",body:text("Bot の受信箱に更新があります。")});
  },
  open:Utils.openExternal,
},connectors);
const serviceChanged=(host:string,name:string)=>intake.serviceChanged(host,name);
const scheduler = setInterval(()=>{
  assistant.recovery.refresh();
  assistant.delegations.refresh();
  assistant.dispatch.refresh();
  assistant.workerWaits.refresh();
  void automation.tick().catch(()=>console.warn("Agent scheduler failed"));
  void intake.tick().catch(()=>console.warn("Agent intake deferred"));
  if (!automation.processing && !intake.processing) {
    void assistant.agentTurns.tick().catch(()=>console.warn("Agent notification deferred"));
  }
},5000);
const reminders = setInterval(()=>{
  void automation.discoverPreparations().catch(()=>console.warn("Meeting preparation deferred"));
  void calendar.remind().then(()=>notices.sync()).catch(()=>{});
  void tray.updateAgenda(store.preferences.read());
},15_000);
const expiry = setInterval(()=>{ try { meetings.expireAudio(); } catch { console.warn("Audio cleanup deferred"); } },60_000);
const snapshotCanvas:ReturnType<typeof canvasImages> = canvasImages(store,input=>rpc.request.renderCanvas(input));
let closeMCP:(()=>void)|undefined, mcpError:string|undefined;
async function syncMCP() {
  mcpError=undefined;
  if (store.preferences.read().mcp==="off") {
    closeMCP?.(); closeMCP=undefined;
  } else if (!closeMCP) {
    try { closeMCP=await listenLocal(root,localMCP(store,(id,kind)=>changed({kind,id}),snapshotCanvas,(image,signal)=>media.preview(image,signal)),store.workspace); }
    catch { mcpError="Local MCP を起動できません。保存先の長さとアクセス権を確認してください。"; }
  }
}
let mcpReady = syncMCP();

function requireIdle() {
  if (meetings.active || updates.status === "restarting") throw new Error("録音と文字起こしを完了してください。");
}

const packages = agentPackages({root, helper:nativeHelper, assistant:store.assistant, idle:requireIdle,
  changed:id => changed({kind:"agents", id}), show:Utils.showItemInFolder,
  readUrl:async (url,signal) => decodePackage(nativeHelper, await downloadBot(url,fetch,signal)),
  chooseSource:async () => (await Utils.openFileDialog({canChooseFiles:true, canChooseDirectory:true, allowsMultipleSelection:false}))[0],
  chooseDirectory:async () => (await Utils.openFileDialog({canChooseFiles:false, canChooseDirectory:true, allowsMultipleSelection:false}))[0]});
const backups=backupRequests({root,helper:nativeHelper,local:store.backups,idle:requireIdle,
  volume:(location,signal)=>provider.volumes.backups(location,signal),
  restored: () => { changed({kind:"projects"}); changed({kind:"pending"}); },
  google:()=>google.access("drive"),show:Utils.showItemInFolder,trash:Utils.moveToTrash,
  chooseDirectory:()=>Utils.openFileDialog({canChooseFiles:false,canChooseDirectory:true,allowsMultipleSelection:false}),
  choose:async()=> (await Utils.openFileDialog({canChooseFiles:true,canChooseDirectory:false,allowsMultipleSelection:false,allowedFileTypes:"gz"}))[0]});
const locations=storageLocations({
  preferences:store.preferences,accounts:()=>provider.volumes.accounts(),
  change:input=>provider.volumes.change(input,url=>Utils.openExternal(browserLogin(input.host,url))),
  signOut:host=>provider.gatewayLogout(host),cancelSignIn:()=>provider.volumes.cancel(),
  cancelBackup:()=>{backups.cancelBackup({});},changed:()=>changed({kind:"preferences"}),
});
function refreshPreferences(previous:Preferences,next:Preferences) {
  meetings.captureSharing(next.analyzeCaptures);
  const display = appearanceOf(next);
  shell.setChoice(display.appLanguage);
  menu.refresh();
  captionSize = display.textSize;
  for (const view of BrowserView.getAll()) {
    try { view.rpc?.send.appearanceChanged(display); } catch { console.warn("Window appearance update unavailable"); }
  }
  assistant.preferencesChanged(previous,next);
  const sameScope = sameCalendarScope(previous,next);
  if (!sameScope) {
    calendar.reset();
    changed({kind:"tasks",agent:""});
  }
  void tray.updateAgenda(next,true);
  const filters = Object.keys(defaultCalendarFilter) as (keyof CalendarFilter)[];
  const agendaUnchanged = sameScope && filters.every(key=>previous[key]===next[key]);
  changed(agendaUnchanged ? {kind:"preferences",agendaUnchanged:true} : {kind:"preferences"});
}
const preferences = preferenceRequests({
  workspaceNames:registry.workspaceNames,
  providerChanged:(previous,next)=>{
    assistant.preferencesChanged(previous,next);
    changed({kind:"preferences"});
  },
  speech,
  preferences: store.preferences,
  meetingApplications: meetingApps.list,
  runtime: provider,
  googleStatus: () => google.status(),
  checkVolume:locations.check,
  chooseProfile: async () => (await Utils.openFileDialog({canChooseFiles:true,canChooseDirectory:false,allowsMultipleSelection:false}))[0],
  confirmShorterRetention: async () => {
    const {response} = await Utils.showMessageBox({type:"warning",title:text("音声の保存期間を短縮"),
      message:text("期限を過ぎた文字起こし済みの録音は削除されます。元に戻せません。"),
      buttons:[text("期間を短縮"),text("キャンセル")],defaultId:1,cancelId:1});
    return response === 0;
  },
  didSave: async (previous, next) => {
    refreshPreferences(previous,next);
    liveCanvas.sync(previous.liveCanvas && !next.liveCanvas);
    automation.interruptReview();
    if (previous.backupLocation !== next.backupLocation) backups.cancelBackup({});
    meetings.expireAudio();
    callMonitor.sync(meetings.active, next);
    if (previous.customRanking !== next.customRanking || JSON.stringify(previous.searchWeights) !== JSON.stringify(next.searchWeights)) {
      changed({kind:"ranking"});
    }
    await (mcpReady = mcpReady.then(syncMCP));
  },
});

const chatRequests=assistant.requests(id=>meetings.materializeMeeting(id));
const drawingCanvas=(id:string)=>{
  const {canvasRecording,canvasRunning}=liveCanvas.state(id);
  const {generating,creatingCanvasThread}=assistant.state(id);
  return !!(canvasRecording || canvasRunning || creatingCanvasThread || generating==="canvas");
};
const drafts=new ChatDrafts(chatRequests.prepareChatImage,changed,store.assistant);
const outboxes=new ChatOutboxes(chatRequests,address=>assistant.outboxState(address),changed,(host,name)=>provider.serviceSignal(host,name));
const reviewRequests=reviewTriageRequests(store.preferences,{
  models:(...args)=>provider.models(...args),supportsTriage:host=>provider.supportsTriage(host),gatewayLogout:locations.signOut,
},refreshPreferences);
const chats=chatWindows({store,appearance,changed,
  services:()=>({openAgentLink:links.openAgentLink,showCanvas:({id})=>canvases.show(id),...plugins.chat,...assistant.requests(id=>meetings.materializeMeeting(id)),...outboxes.requests,...drafts.requests,
    autoReviewConfig:reviewRequests.autoReviewConfig,saveAutoReview:reviewRequests.saveAutoReview,
    ...libraryRequests(store,meetings,changed,drawingCanvas),...automation.requests(),models:preferences.models,gateways:()=>provider.gateways()}),
  showMain:destination=>{revealWindow(window);rpc.send.showMain(destination);},
  openGatewaySettings:()=>{revealWindow(window);return rpc.request.revealSetting(gatewayDestination);},
});

function busy(): boolean {
  return meetings.busy || fileSaves.busy || mainControls.choosing || driveActivity.busy || diagnostics.busy || images.processing || assistant.busy || outboxes.pending || drafts.pending || automation.processing || intake.processing || liveCanvas.processing || packages.busy || plugins.busy || web.busy;
}

const updates: ReturnType<typeof appUpdates> = appUpdates({
  busy,
  lockView: async () => await chats.canReload() && rpc.request.canReload({lock:true}),
  changed: status => {
    if (status === "ready" || status === "available") localLog.record(status === "ready" ? "updateReady" : "updateAvailable");
    menu.refresh();
    notices.sync();
    tray.refresh();
    try { rpc.send.updateChanged({status}); } catch { console.warn("Update notice unavailable"); }
  },
});

const recordingSetupControls = recordingSetupRequests(meetings,store.preferences,microphoneControls,()=>{
  changed({kind:"preferences"});
},speech);
const measureStorage = storageUsage(()=>storageBytes(root,databaseName));
const fileRequests = exportRequests({
  ...driveFiles, saves:fileSaves, manualDrive:driveJobs.manual, references, snapshotCanvas, openInObsidian,
  copySummary: data => copySummary(nativeHelper, data),
  chooseDirectory: () => shutdown || driveActivity.confirming ? Promise.resolve([]) : mainControls.choosePath("directory"),
  loginDrive:(signal,loginUntil)=>loginSummaryDrive(signal,loginUntil,async()=>{
    if (shutdown || driveActivity.confirming) return;
    return (await mainControls.choosePath("oauth",signal))[0];
  }),
  showItemInFolder: Utils.showItemInFolder,
  clipboardWriteText: Utils.clipboardWriteText,
  clipboardWriteImage: Utils.clipboardWriteImage,
});
const rpc = BrowserView.defineRPC<API>({
  maxRequestTime:20_000,
  handlers: {
    requests: {
      appearance: ({systemLanguage}) => {
        if (shell.setSystem(systemLanguage)) {
          menu.refresh();
          void tray.updateAgenda(store.preferences.read(), true);
        }
        return appearance();
      },
      ...updates.requests,
      storageBytes: () => measureStorage().catch(()=>null),
      ...libraryRequests(store,meetings,changed,drawingCanvas),
      ...pages.requests,
      ...rankingRequests(store.searchBenchmark),
      ...dictionaries.handlers,
      ...chatFiles.handlers,
      ...registry.handlers,
      connections:async input=>{
        const models=registry.models();
        let disconnected:string|undefined;
        const apply=()=>registry.handlers.connections(input,async host=>{
          if (await provider.resetUnityGateway(host)) disconnected=host;
        },serviceChanged);
        try {
          return await (changesModelCredential(input) ? provider.changeCredential(apply) : apply());
        } finally {
          if (input.action==="edit" || input.action==="remove" || input.action==="logout" || input.action==="login") intake.recheck();
          if (disconnected || input.action==="logout" || input.action==="removeModel") {
            const remaining=new Set(registry.models().map(row=>row.id));
            const removed=models.filter(row=>!remaining.has(row.id));
            const {previous,next}=store.preferences.disconnectUnity(removed,disconnected);
            refreshPreferences(previous,next);
            changed({kind:"agents"});
          } else if (input.action==="syncModels" || input.action==="model" || input.action==="rename") changed({kind:"preferences"});
        }
      },
      piLaunchSettings:({harness="Pi"})=>{
        if (harness!=="Pi") throw new Error("実行設定を読み込めませんでした。");
        return launch.read();
      },
      changePiLaunch:async request=>{
        const {harness="Pi"}=request;
        if (harness!=="Pi") throw new Error("実行設定を読み込めませんでした。");
        const result=await launch.handlers.changePiLaunch(request);
        if (request.change.action!=="registry") provider.launchChanged();
        return result;
      },
      ...plugins.settings,
      ...web.handlers,
      ...plugins.chat,
      ...fileTransport(fileRequests,result=>notifyObserver("File export",()=>rpc.send.fileResult(result))),
      ...chatRequests,
      ...outboxes.requests,
      ...drafts.requests,
      ...chats.requests,
      ...preferences,
      ...backups,
      ...locations.requests,
      ...views.requests,
      openAgentLink:links.openAgentLink,
      takeAgentChat:links.takeAgentChat,
      ...packages.requests,
      ...intake.requests(),
      signedIn:()=>provider.signedIn(),
      signIn:async({provider:name})=>{
        await provider.signIn(name,Utils.openExternal);
        if (!(await provider.models(true,name)).some(item=>item.provider===name))
          throw new Error("モデルを取得できません。接続と利用権限を確認してください。");
      },
      settingsModels:async({refresh})=>{
        const {models,keyProviders}=await provider.listModels(refresh===true);
        return {models:modelCatalog(models,store.preferences.read().modelVisibility,registry.workspaceNames()),keyProviders};
      },
      changeModelKey:({provider:name,key})=>provider.credential(name,key),
      cancelSignIn:()=>provider.cancelSignIn(),
      signOut:({provider:name})=>provider.signOut(name),
      gateways:()=>provider.gateways(),
      gatewayLogin:({host,service})=>{
        const authorize=()=>provider.gatewayLogin(host,service,Utils.openExternal);
        return service ? registry.serviceLogin(host,service,authorize,serviceChanged) : authorize();
      },
      ...reviewRequests,
      gatewayRefresh:({host})=>provider.gatewayRefresh(host),
      gatewayServices:async input=>{
        await provider.gatewayServices(input);
        registry.servicesSaved(input.host,input.services);
        intake.servicesSaved(input);
      },
      mcpConfig: async ({client,write,copy})=>{
        await mcpReady;
        if (!mcpClients.includes(client) || typeof write!=="boolean") throw new Error("登録先を選択してください。");
        const value=registration(client,write,resolve("bun"),["--no-install",resolve("../Resources/dahlia-mcp.ts"),"--workspace-id",store.workspace,
          ...profile ? ["--dev-profile",profile] : []]);
        if (copy===true) Utils.clipboardWriteText(value);
        return {registration:value,error:mcpError};
      },
      ...automation.requests(),
      ...calendarRequests,
      respondEvent:async target=>{
        await calendarRequests.respondEvent(target);
        void tray.updateAgenda(store.preferences.read(),true);
      },
      googleStatus:()=>google.status(),
      connectGoogle:async({access})=>{
        backups.cancelBackup({});
        const status=await google.connect(access,Utils.openExternal,()=>{
          store.preferences.googleCalendarChanged();
          changed({kind:"tasks",agent:""});
        });
        calendar.reset();
        notices.sync();
        return status;
      },
      cancelGoogle:()=>google.cancel(),
      googleCalendars:async()=>googleCalendars(await google.access("calendar")),
      ...calendarDirectory(()=>store.preferences.read(),()=>macCalendars(nativeHelper),openCalendarApplication),
      disconnectGoogle:()=>{ backups.cancelBackup({}); return google.disconnect(()=>{
        const settings=store.preferences.read();
        store.preferences.save({...settings,backupLocation:settings.backupLocation==="drive" ? "mac" : settings.backupLocation,...withoutGoogle(settings)});
        changed({kind:"preferences"});
        changed({kind:"tasks",agent:""});
        calendar.reset();
        notices.sync();
        void tray.updateAgenda(store.preferences.read(), true);
      }); },
      ...workspaceRequests(store, meetings, assistant, liveCanvas, calendar, driveJobs.state),
      dismissMeetingError: meetingErrors.dismiss,
      edit: edit => {
        const kind = meetings.edit(edit);
        if (!kind) return;
        pages.invalidate(kind);
        if (kind==="meeting") notifyObserver("Chat windows",()=>chats.notify({kind:"meeting",id:edit.id}));
        notifyObserver("Canvas windows",()=>canvases.changed(edit.id));
      },
      recover: ({ workspace, page }) => store.recover(workspace, page, slot=>calendar.recoverOccurrence(slot)),
      ...recordingRequests(meetings, store, () => changed({kind:"pending"})),
      ...deviceRequests(media, Utils.openExternal),
      ...recordingSetupControls,
      ...diagnostics.requests,
      ...localLog.requests,
      ...audioUsage.requests,
      showCanvas: ({id})=>canvases.show(id),
      copyCanvasLink: ({id})=>canvases.copy(id),
      interruptCanvas:({id})=>liveCanvas.interrupt(id),
      capture: ({ id }) => meetings.capture(id),
      image: input => {
        store.requireImageVersion(input);
        return store.image(input.id,input.shot,input.original);
      },
      imageText: input => {
        store.requireImageVersion(input);
        return store.imageText(input.id,input.shot);
      },
      editImage: input=>images.edit(input),
      controlImageJob: input=>images.control(input),
      removeImageAnalysis: input=>images.removeAnalysis(input),
    },
  },
});

// Hold the SQLite lock until the helper has closed its files and finish() indexed them.
let shutdown:"draining"|"ready"|undefined;
Electrobun.events.on("before-quit", event => {
  if (shutdown==="ready") return;
  if (shutdown==="draining") {event.response={allow:false}; return;}
  fileSaves.beginQuit();
  if (mainControls.holdForPicker() || driveActivity.holdQuit()) {event.response={allow:false}; return;}
  fileRequests.cancelSummaryDriveLogin({});
  const saving=fileSaves.shutdown();
  plugins.shutdown();
  web.shutdown();
  dictionaries.close();
  backups.cancelBackup({});
  provider.volumes.cancel();
  google.shutdown();
  callMonitor.shutdown();
  audioUsage.shutdown();
  notices.shutdown();
  images.shutdown();
  clearInterval(deliveries);
  liveCanvas.shutdown();
  clearInterval(reminders);
  clearInterval(expiry);
  closeMCP?.();
  clearInterval(scheduler);
  intake.shutdown();
  automation.shutdown();
  outboxes.shutdown();
  assistant.shutdown();
  provider.cancelSignIn();
  const pending = meetings.shutdown();
  const stoppingTest = diagnostics.shutdown();
  if (!pending && !stoppingTest && !saving) {references.close();return;}
  shutdown="draining";
  event.response = {allow:false};
  void Promise.all([pending,stoppingTest,saving]).then(async ([,,failed])=>{
    references.close();
    // The native dialog blocks the event loop. Recording and diagnostics must finish first.
    if (failed) {
      const title=text("書き出せなかったファイルがあります");
      const message=text("保存先を確認し、アプリを開き直してもう一度書き出してください。");
      await Utils.showMessageBox({type:"warning",title,message,buttons:[text("Dahlia Bun を終了")]})
        .catch(()=>notifyObserver("File export",()=>Utils.showNotification({title,body:message})));
    }
    shutdown="ready";
    Utils.quit();
  });
});

const window = new BrowserWindow({
  title: "",
  titleBarStyle: "hiddenInset",
  frame: mainWindowFrame(Screen.getPrimaryDisplay().workArea),
  url: "views://main/index.html",
  navigationRules: JSON.stringify(["^*", "views://main/*", "about:srcdoc"]),
  rpc,
});
const mainControls=configureWindowControls(window.ptr,Utils.quit);
window.on("close",()=>mainControls.close());

function showMeeting(id?:string,start:RecordingStart=false) {
  revealWindow(window);
  if (id || start) rpc.send.openMeeting({id,start});
}
window.on("close",audioUsage.stop);
window.on("close",()=>{ void diagnostics.stop(); });
window.on("close",pages.close);
window.on("close",canvases.close);
window.on("close",views.close);
window.on("close",chats.close);
const menu = applicationMenu(shell, updates, {
  show: showMeeting, quit: Utils.quit,
  meeting: async () => {
    // Revealing the main window ends marked text in the focused chat.
    if (!await chats.canOpenMeeting()) return;
    showMeeting();
    rpc.send.openMeeting({start:false});
  },
  chat: () => { if (!chats.newChatInFocusedWindow()) { revealWindow(window); rpc.send.newChat({}); } },
  settings: page => { showMeeting(); return rpc.request.revealSetting({page}); },
  update: () => { showMeeting(); return updates.requests.checkForUpdates(); },
  notify: body => Utils.showNotification({title:"Dahlia Bun", body}),
}, ApplicationMenu.setApplicationMenu);
const tray = recordingTray(meetings,showMeeting,menu.select,calendarRequests,updates,shell,()=>media.microphones());
ApplicationMenu.on("application-menu-clicked", event => {
  void menu.select((event as {data:{action:string}}).data.action);
});
menu.refresh();
assistant.recovery.start();
images.refresh(true);
assistant.dispatch.refresh();
void tray.updateAgenda(store.preferences.read());
void updates.start(async notify => sparkle((await Updater.getLocalInfo()).channel, notify));

export async function canReload() {
  return !busy() && await chats.canReload() && await rpc.request.canReload({}) && !busy();
}
