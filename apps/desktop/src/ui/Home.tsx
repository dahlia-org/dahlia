import { projectLabel, translate } from "./language";
import { useEffect, useState } from "react";
import { ArrowRight, CalendarDays, ChevronRight, Compass, FolderPlus, KeyRound, NotebookPen, SlidersHorizontal } from "lucide-react";
import type { Client, State } from "../contract/api";
import type { PendingRecording } from "../contract/media";
import { PendingRecordings } from "./PendingRecordings";
import { ArchivedEdits } from "./recovery/ArchivedEdits";
import type { Meeting } from "../contract/library";
import { ProjectMark } from "./projects/ProjectMark";
import { Upcoming } from "./calendar/Upcoming";
import { date } from "./time";

type Actions = {api:Client; act:(request:Promise<void>)=>Promise<void>};
type Links = {api:Client; state:State; select:(id:string)=>void; projects:(id?:string)=>void};

function Meetings({items,select}:{items:Meeting[];select:Links["select"]}) {
  return items.length ? items.map(item=><button key={item.id} className="row recent-meeting" onClick={()=>select(item.id)}>
    <CalendarDays/><bdi className="truncate">{item.title}</bdi><small>{date(item.created)}</small><ChevronRight/>
  </button>) : <p className="notice">{translate("まだ会議はありません。")}</p>;
}

function Waveform() {
  const peaks = [3,5,7,4,9,14,9,5,8,18,26,16,31,43,23,13,22,31,18,9,6,12,17,8,5,9,15,23,40,29,21,49,36,20,13,21,14,7,5,8,16,11,6,4,6,3];
  return <svg className="waveform" viewBox="0 0 376 112" aria-hidden="true">
    <defs><linearGradient id="wave" x1="0" x2="1"><stop stopColor="#8384ec" stopOpacity=".2"/><stop offset=".28" stopColor="#7166dd"/>
      <stop offset=".55" stopColor="#ba6bca"/><stop offset=".72" stopColor="#ed6580"/><stop offset="1" stopColor="#ff9276" stopOpacity=".18"/></linearGradient></defs>
    <path stroke="url(#wave)" strokeWidth="4.5" strokeLinecap="round" d={peaks.map((height,index)=>`M${8+index*8} ${56-height}v${height*2}`).join("")}/>
  </svg>;
}

export function Home({api,state,select,projects,openNote,openSettings,checkAccess,guide,resume,act,openRecording}:Links & Actions & {
  openNote:(id?:string)=>void; openSettings:()=>void; checkAccess:()=>void; openRecording:(target:PendingRecording)=>void;
  guide?:()=>void; resume:boolean;
}) {
  const [recent,setRecent] = useState<Awaited<ReturnType<Client["recents"]>>>();
  const [error,setError] = useState("");
  useEffect(()=>{
    let active=true;
    api.recents({}).then(data=>{if (active) {setRecent(data); setError("");}})
      .catch(reason=>{if (active) setError(String(reason));});
    return ()=>{active=false;};
  },[api,state.libraryRevision]);
  const empty = recent && !recent.meetings.length && !recent.projects.length && !state.job;
  const setup = guide && <button className="quiet setup-entry" onClick={guide}><Compass/>{translate(resume ? "初期設定を再開" : "初期設定ガイド")}</button>;
  const start = <div className="actions start-meeting">
    <button onClick={()=>openNote()}><NotebookPen/>{translate("メモから始める")}</button>
  </div>;
  return <section className="panel details library home" aria-label={translate("ホーム")}>
    {!empty && <header><h2>{translate("ホーム")}</h2>{recent && start}</header>}
    {recent && !empty && resume && !state.job && setup}
    {state.calendarEnabled && <Upcoming api={api} select={select} source={state.calendarSource}/>}
    <PendingRecordings api={api} state={state} act={act} openRecording={openRecording}/>
    <ArchivedEdits api={api} workspace={state.workspace} openNote={openNote}/>
    {error && <p role="alert">{error}</p>}
    {empty ? <div className="welcome">
      <Waveform/>
      <h2>{translate("ミーティングを始める")}</h2>
      <p>{translate("会話を録音して文字に残すか、先にメモを準備できます。")}</p>
      {start}
      <div className="actions welcome-options">
        {setup || <button className="quiet" onClick={openSettings}><SlidersHorizontal/>{translate("録音と文字起こしの設定")}</button>}
        <button className="quiet" onClick={checkAccess}><KeyRound/>{translate("アクセス権を確認")}</button>
      </div>
    </div> : recent && <>
      <section><h3>{translate("最近更新したミーティング")}</h3><Meetings items={recent.meetings} select={select}/></section>
      <section><div className="actions"><h3>{translate("プロジェクト")}</h3><button className="quiet" onClick={()=>projects()}>{translate("すべてのプロジェクト")}<ArrowRight/></button></div>
        {recent.projects.length ? recent.projects.map(item=><button key={item.id} className="row" onClick={()=>projects(item.id)}>
          <ProjectMark appearance={item.appearance}/><bdi className="truncate">{projectLabel(item.name)}</bdi><ChevronRight/></button>) :
          <button className="quiet" onClick={()=>projects()}><FolderPlus/>{translate("プロジェクトを作成")}</button>}</section>
    </>}
  </section>;
}

