import { Tray, Utils, type MenuItemConfig } from "electrobun/bun";
import { canJoinAndRecord, type CalendarRequests } from "../contract/calendar";
import type { MenuBarPreferences } from "../contract/appearance";
import { joinPlan, type JoinPlan, type RecordingPreferences } from "../contract/recording-preferences";
import type { Handlers } from "../contract/request";
import type { Media } from "../platform/media";
import { TrayInputs } from "./tray-inputs";
import { captionMenu, captionSelection } from "./tray-captions";
import type { Meetings } from "./meetings";
import type { UpdateStatus } from "../contract/updates";
import type { ShellLanguage } from "./shell-language";
import { todayAgenda, type TrayAgenda } from "./tray-agenda";
import { captureDescription } from "./meeting-notice-content";
import { updateMenuItem } from "./application-menu";

type MenuAgenda = TrayAgenda & {incomplete:boolean; plan:JoinPlan};

export function recordingTray(meetings:Meetings, show:(id?:string,start?:boolean)=>void, select:(action:"panel" | "update")=>Promise<void>,
  calendar: Pick<Handlers<CalendarRequests>, "upcoming" | "eventMeeting" | "joinEvent" | "joinAndRecord">, updates: {status:UpdateStatus},
  {language, text}: Pick<ShellLanguage, "language" | "text">, microphones:Media["microphones"]) {
  const tray = new Tray({title:"Dahlia"});
  let last:string|undefined;
  let agenda: MenuAgenda | undefined;
  let revision = 0;
  let request = 0;
  const inputs = new TrayInputs(microphones,()=>{ last=undefined; refresh(); },text);
  const refresh = () => {
    const job = meetings.active;
    const recovery = job?.recovery;
    const key = [language(), revision, job?.phase, job?.recording, job?.inputs?.revision, job?.live, job?.captionControl?.revision,
      job?.captionOverlay?.id, recovery?.id, recovery?.pending, meetings.busy, updates.status].join(":");
    if (key===last) return;
    const labels = {starting:"準備中",recording:"● 録音中",stopping:"保存中",transcribing:"文字起こし中"} as const;
    tray.setTitle(job ? text(labels[job.phase]) : agenda?.title ?? "Dahlia");
    const menu = [{label:text(job ? "処理中の会議を表示" : "Dahlia Bun を表示"),action:"show"}];
    menu.push({label:text("録音パネルを表示"),action:"panel"});
    if (!job) menu.push({label:text("新規ミーティングで録音"),action:"record"});
    if (job?.phase==="recording") menu.push({label:text("録音を停止"),action:`stop:${job.recording}`},
      {label:text("範囲を選択して撮影…"),action:`capture:${job.recording}`});
    if (job?.phase==="recording" && job.live) menu.push(job.captionOverlay
      ? {label:text("字幕ウィンドウを閉じる"), action:`hide-captions:${job.recording}:${job.captionOverlay.id}`}
      : {label:text("字幕を別ウィンドウで表示"), action:`show-captions:${job.recording}`});
    if (job?.phase==="transcribing") menu.push({label:text("文字起こしを中止"),action:`cancel:${job.recording}`});
    const entries: MenuItemConfig[] = menu.map(item=>({type:"normal",...item}));
    const sources=inputs.menu(job);
    if (sources) entries.push(sources);
    const captions=captionMenu(job,{language,text});
    if (captions) entries.push(captions);
    if (job?.phase==="recording" && recovery) {
      const label=text(recovery.pending ? "再開中…" : recovery.source==="mic" ? "マイクを再開" : "Mac の音声を再開");
      entries.push({type:"normal",label,enabled:!recovery.pending && !job.inputs?.pending,action:`resume:${job.recording}:${recovery.id}`});
    }
    if (agenda) {
      entries.push({type:"divider"}, {type:"normal", enabled:false,
        label:text(agenda.incomplete ? "今日の予定 · 一部を取得できませんでした" : agenda.items.length ? "今日の予定 · 会議を開く" : "今日の残りの予定はありません")});
      const joinLabel = `${text("参加して録音")} · ${captureDescription(agenda.plan,text)}`;
      agenda.items.forEach((item, index) => {
        const {label, host} = item;
        const action = `event:${revision}:${index}`;
        if (!host) { entries.push({type:"normal", label, action}); return; }
        const submenu: MenuItemConfig[] = [
          {type:"normal", label:`${text("会議に参加")} · ${host}`, action:`join:${revision}:${index}`},
          {type:"normal", label:text("会議を開く"), action},
        ];
        if (canJoinAndRecord(item)) submenu.push({type:"divider"}, {type:"normal", label:joinLabel, enabled:!meetings.busy, action:`join-record:${revision}:${index}`});
        entries.push({type:"normal",label,submenu});
      });
    }
    const update = updateMenuItem(updates.status, text);
    if (update) entries.push({type:"divider"}, update);
    tray.setMenu(entries);
    last = key;
  };
  function setAgenda(next?: MenuAgenda) {
    if (JSON.stringify(next) === JSON.stringify(agenda)) return;
    agenda = next;
    revision++;
    refresh();
  }
  async function updateAgenda(settings: MenuBarPreferences & RecordingPreferences & {calendar: boolean}, reset = false) {
    const current = ++request;
    if (reset || !settings.calendar || !settings.menuBarEvents) setAgenda();
    if (reset) refresh();
    if (!settings.calendar || !settings.menuBarEvents) return;
    try {
      const {events,missing} = await calendar.upcoming({});
      if (current === request) setAgenda({...todayAgenda(events, settings, Date.now(), language()),incomplete:missing.length>0,plan:joinPlan(settings)});
    } catch {
      if (current === request) setAgenda();
    }
  }
  tray.on("tray-clicked", event=>{
    const {action} = (event as {data:{action:string}}).data;
    const job = meetings.active;
    const failed = () => Utils.showNotification({title:"Dahlia Bun",body:text("操作できませんでした。会議の状態をご確認ください。")});
    try {
      const selection=inputs.select(action);
      const captions=captionSelection(job,action);
      if (selection) void meetings.changeInput(selection).catch(failed);
      else if (captions) void meetings.changeCaptions(captions).catch(failed);
      else if (action==="show") show(job?.meeting);
      else if (action==="update" || action==="panel") void select(action);
      else if (action==="record" && !job) show(undefined,true);
      else if (action?.startsWith(`join:${revision}:`)) {
        const item = agenda?.items[Number(action.split(":")[2])];
        if (item?.host) void Promise.resolve(calendar.joinEvent({event:item.event, start:item.start, host:item.host})).catch(failed);
      }
      else if (action?.startsWith(`join-record:${revision}:`) && agenda && !meetings.busy) {
        const item = agenda.items[Number(action.split(":")[2])];
        if (canJoinAndRecord(item)) void Promise.resolve(calendar.joinAndRecord({event:item.event, start:item.start, host:item.host, plan:agenda.plan}))
          .then(id=>show(id)).catch(failed);
      }
      else if (action?.startsWith(`event:${revision}:`)) {
        const item = agenda?.items[Number(action.split(":")[2])];
        if (item) void Promise.resolve(calendar.eventMeeting({event:item.event, start:item.start})).then(id=>show(id)).catch(failed);
      }
      else if (job && action===`stop:${job.recording}`) meetings.stop(job.recording);
      else if (job?.live && action===`show-captions:${job.recording}`) meetings.setCaptionOverlay({recording:job.recording,action:"show"});
      else if (job?.captionOverlay && action===`hide-captions:${job.recording}:${job.captionOverlay.id}`) {
        meetings.setCaptionOverlay({recording:job.recording, action:"hide", overlay:job.captionOverlay.id});
      }
      else if (job?.phase==="recording" && job.recovery && !job.recovery.pending && action===`resume:${job.recording}:${job.recovery.id}`) {
        void meetings.resumeInput(job.recording,job.recovery.id).catch(failed);
      }
      else if (job && action===`cancel:${job.recording}`) meetings.cancel(job.recording);
      else if (job?.phase==="recording" && action===`capture:${job.recording}`) void meetings.capture(job.meeting).catch(failed);
    } catch { failed(); }
  });
  refresh();
  return {refresh, updateAgenda};
}
