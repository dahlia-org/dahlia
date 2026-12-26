import { language, projectLabel, translate } from "./language";
import { useEffect, useState } from "react";
import { ArrowRight, CalendarDays, ChevronRight, Compass, Database, FolderPlus, Inbox, KeyRound, SquarePen, SlidersHorizontal } from "lucide-react";
import { useAgentDirectory } from "./agents/AgentDirectory";
import type { Client, State, StorageBytes } from "../contract/api";
import type { PendingRecording } from "../contract/media";
import { PendingRecordings } from "./PendingRecordings";
import { ArchivedEdits } from "./recovery/ArchivedEdits";
import type { Meeting } from "../contract/library";
import { ProjectQuery } from "./projects/ProjectQuery";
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

function ProjectList({items,projects}:{items:State["projects"];projects:Links["projects"]}) {
  return <section><div className="actions"><h3>{translate("プロジェクト")}</h3><button className="quiet" onClick={()=>projects()}>{translate("すべてのプロジェクト")}<ArrowRight/></button></div>
        {items.length ? items.map(item=><button key={item.id} className="row" onClick={()=>projects(item.id)}>
          <ProjectMark appearance={item.appearance}/><bdi className="truncate">{projectLabel(item.name)}</bdi><ChevronRight/></button>) :
          <button className="quiet" onClick={()=>projects()}><FolderPlus/>{translate("プロジェクトを作成")}</button>}</section>;
}

export function Workspace({api,state,projects,select}:Links) {
  return <section className="panel details library workspace-overview" aria-label={translate("ワークスペース")}>
    <header><h2>{translate("ワークスペース")}</h2></header>
    <ProjectList items={state.projects} projects={projects}/>
    <section>
      <h3>{translate("最近更新したミーティング")}</h3>
      <ProjectQuery revision={state.libraryRevision} load={()=>api.recents({})}>
        {recent=><Meetings items={recent.meetings} select={select}/>}
      </ProjectQuery>
    </section>
  </section>;
}

function formatBytes(bytes:number) {
  const index = bytes>=1e9 ? 3 : bytes>=1e6 ? 2 : bytes>=1e3 ? 1 : 0;
  const unit = ["byte","kilobyte","megabyte","gigabyte"][index];
  return new Intl.NumberFormat(language(),{style:"unit",unit,maximumFractionDigits:1}).format(bytes/1000**index);
}

function StorageSummary({api}:{api:Client}) {
  const [bytes,setBytes] = useState<StorageBytes|null>();
  const [expanded,setExpanded] = useState(false);
  useEffect(()=>{
    let active=true;
    api.storageBytes({}).catch(()=>null).then(value=>{if (active) setBytes(value);});
    return ()=>{active=false;};
  },[api]);
  const parts = [
    ["recordings",translate("録音")],["database",translate("データベース（画像を含む）")],
    ["backups",translate("バックアップ")],["ai",translate("AI 関連")],["other",translate("その他")],
  ] as const;
  const total = bytes && Object.values(bytes).reduce((sum,value)=>sum+value,0);
  return <>
    <button className="storage-summary" disabled={!bytes} aria-expanded={expanded} onClick={()=>setExpanded(!expanded)}>
      <Database aria-hidden/><span>{translate("ローカルストレージ使用量")}
        <strong>{total===undefined ? translate("読み込み中…") : total===null ? translate("取得できません") : formatBytes(total)}</strong>
        {bytes && <span className="storage-bar" aria-hidden>
          {parts.map(([key])=><i key={key} data-part={key} style={{flexGrow:bytes[key]}}/>)}
        </span>}
      </span><ChevronRight aria-hidden/>
    </button>
    {expanded && bytes && <dl className="storage-breakdown" aria-label={translate("ストレージの内訳")}>
      {parts.map(([key,label])=><div key={key}>
        <dt><i data-part={key}/>{label}</dt><dd>{formatBytes(bytes[key])}</dd>
      </div>)}
    </dl>}
  </>;
}

export function Home({api,state,select,projects,openInbox,openNote,openSettings,checkAccess,guide,resume,act,openRecording}:Links & Actions & {
  openInbox:()=>void;
  openNote:(id?:string)=>void; openSettings:()=>void; checkAccess:()=>void; openRecording:(target:PendingRecording)=>void;
  guide?:()=>void; resume:boolean;
}) {
  const {counts,error:inboxError} = useAgentDirectory();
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
  return <section className="panel details library home" aria-label={translate("ダッシュボード")}>
    <header>
      <h2>{translate("ダッシュボード")}</h2>
      <button className="primary" onClick={()=>openNote()}><SquarePen/>{translate("新しいミーティング")}</button>
    </header>
    {recent && !empty && resume && !state.job && setup}
    <PendingRecordings api={api} state={state} act={act} openRecording={openRecording}/>
    <ArchivedEdits api={api} workspace={state.workspace} openNote={openNote}/>
    {state.calendarEnabled && <Upcoming today api={api} source={state.calendarSource}/>}
    <div className="dashboard-summary">
      <button onClick={openInbox}>
        <Inbox aria-hidden/><span>{translate("Bot の受信箱")}
          <strong>{inboxError ? translate("取得できません") : counts.total ? translate("未読 {0} 件",counts.total) : translate("未読はありません")}</strong>
        </span><ChevronRight aria-hidden/>
      </button>
      <StorageSummary api={api}/>
    </div>
    {error && <p role="alert">{error}</p>}
    {recent && <>
      <section><h3>{translate("最近更新したミーティング")}</h3><Meetings items={recent.meetings} select={select}/></section>
      {empty ? <div className="actions dashboard-setup">
        {setup || <button className="quiet" onClick={openSettings}><SlidersHorizontal/>{translate("録音と文字起こしの設定")}</button>}
        <button className="quiet" onClick={checkAccess}><KeyRound/>{translate("アクセス権を確認")}</button>
      </div> : <ProjectList items={recent.projects} projects={projects}/>}
    </>}
  </section>;
}

