import { projectLabel, translate } from "./language";
import { useState } from "react";
import { Folder, FolderPlus, MessagesSquare, Star, Trash2, Undo2 } from "lucide-react";
import type { Client, State } from "../contract/api";
import { Upcoming } from "./calendar/Upcoming";
import { LinkedEvent } from "./calendar/LinkedEvent";
import { ProjectEditor } from "./projects/ProjectEditor";
import { ProjectMark } from "./projects/ProjectMark";
import { MeetingParticipants } from "./MeetingParticipants";
import "./meeting-info.css";
import { MeetingLabels } from "./MeetingLabels";

type Props = {api: Client; id: string; state: State; act: (request: Promise<void>) => Promise<void>; notify: (message: string) => void; openChat:()=>void};

export function MeetingInfo({api,id,state,act,notify,openChat}: Props) {
  const [editing,setEditing] = useState<string>();
  const {metadata,projects} = state;
  const linked = metadata?.event ?? state.draftEvent;
  const projectId = metadata ? metadata.projectId : state.meeting?.initialProject;
  const selected = projects.find(item => item.id === projectId)?.id ?? null;
  const project = projects.find(item => item.id === editing);
  const update = (fields: Omit<Parameters<Client["organize"]>[0],"id">) => act(api.organize({id,...fields}));
  return <section className="details meeting-info">
    <div className="actions info-shortcuts">
      <button onClick={openChat}><MessagesSquare/>{translate("会議チャット")}</button>
      <button aria-pressed={!!metadata?.favorite} onClick={() => update({favorite:!metadata?.favorite})}>
        <Star fill={metadata?.favorite ? "currentColor" : "none"}/>{metadata?.favorite ? translate("お気に入りから外す") : translate("お気に入りに追加")}</button>
    </div>
    {linked ? <LinkedEvent api={api} id={id} linked={linked} enabled={state.calendarEnabled} trashed={!!metadata?.trashed}/>
      : state.calendarEnabled && <Upcoming api={api} id={id}/>}
    {metadata && <MeetingLabels key={id} api={api} id={id} labels={metadata.labels} trashed={metadata.trashed} notify={notify}/>}
    <MeetingParticipants linked={!!linked} key={"participants:"+id} api={api} id={id} value={metadata?.participants ?? state.draftEvent?.participants ?? ""} notify={notify}/>
    <section className="info-projects">
      <div className="label-heading">
        <h3><Folder/>{translate("プロジェクト")}</h3>
        <button className="quiet" onClick={()=>setEditing("")}><FolderPlus/>{translate("新規プロジェクト")}</button>
      </div>
      <div className="actions project-membership">
        <label><input type="radio" name="project" checked={selected === null}
          onChange={() => update({expectedProjectId:selected, projectId:null})}/>{translate("未分類")}</label>
      </div>
      {projects.map(item => <div key={item.id} className="actions project-membership">
        <label><input type="radio" name="project" checked={selected === item.id}
          onChange={() => update({expectedProjectId:selected, projectId:item.id})}/><ProjectMark appearance={item.appearance}/><bdi>{projectLabel(item.name)}</bdi></label>
        <button className="quiet" onClick={() => setEditing(item.id)}>{translate("編集")}</button>
      </div>)}
      {editing !== undefined && <ProjectEditor key={editing} api={api} project={project} close={()=>setEditing(undefined)} done={()=>setEditing(undefined)}/>}
    </section>
    <footer>
      <button className={metadata?.trashed ? "restore-meeting" : "trash-meeting"} disabled={state.job?.meeting === id || !metadata} onClick={() => update({trashed:!metadata?.trashed})}>
        {metadata?.trashed ? <><Undo2/>{translate("元に戻す")}</> : <><Trash2/>{translate("ゴミ箱に移動")}</>}</button>
    </footer>
  </section>;
}
