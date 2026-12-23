import { FolderPlus } from "lucide-react";
import { useState } from "react";
import type { Client } from "../../contract/api";
import type { Project } from "../../contract/library";
import { translate } from "../language";
import { ProjectEditor } from "./ProjectEditor";
import { ProjectMark } from "./ProjectMark";

type Props = {api:Client; projects:Project[]; selected?:string; open:(id:string)=>void; pinnedOnly?:boolean};

export function ProjectSidebar({api, projects, selected, open, pinnedOnly}:Props) {
  const [creating, create] = useState(false);
  const pinned = projects.filter(project => project.pinned);
  const others = pinnedOnly ? [] : projects.filter(project => !project.pinned);
  function row(project:Project) {
    return <button key={project.id} className={project.pinned ? "row pinned-project" : "row"}
      aria-current={project.id === selected} aria-description={project.name} onClick={() => open(project.id)}>
      <ProjectMark appearance={project.appearance}/><bdi className="truncate">{project.name}</bdi>
    </button>;
  }
  return <>
    {!pinnedOnly && <button className="new-project" onClick={() => create(true)}><FolderPlus/>{translate("新規プロジェクト")}</button>}
    {!!pinned.length && <><div className="list-heading">{translate("固定したプロジェクト")}</div>{pinned.map(row)}</>}
    {!!others.length && <><div className="list-heading">{translate(pinned.length ? "その他のプロジェクト" : "プロジェクト")}</div>{others.map(row)}</>}
    {!pinnedOnly && !projects.length && <p className="notice">{translate("プロジェクトはまだありません。")}</p>}
    {creating && <ProjectEditor api={api} close={() => create(false)} done={id => { create(false); if (id) open(id); }}/>}
  </>;
}
