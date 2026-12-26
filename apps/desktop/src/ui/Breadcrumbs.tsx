import { FileText, LayoutGrid } from "lucide-react";
import { useState } from "react";
import type { Client, State } from "../contract/api";
import { unassigned } from "../contract/library";
import { Crumb } from "./Crumb";
import { projectLabel, translate } from "./language";
import { ProjectQuery } from "./projects/ProjectQuery";
import { ProjectMark } from "./projects/ProjectMark";
import { ProjectMeetingList } from "./projects/ProjectMeetingList";

type Props = {
  openWorkspace: () => void;
  api: Pick<Client, "projectMeetings" | "projectActivity">;
  state: Pick<State, "projects" | "libraryRevision">;
  projectId?: string | null;
  meeting?: {id: string; title: string} | null;
  projects: (id?: string) => void;
  select: (id: string) => void;
};

function MeetingOptions({api, state, id, select, meeting}: Pick<Props, "api" | "state" | "select" | "meeting"> & {id: string}) {
  const [offset, page] = useState(0);
  return <ProjectMeetingList menu current={meeting?.id} api={api} revision={state.libraryRevision} id={id} offset={offset} page={page} select={select}/>;
}

export function Breadcrumbs({api, state, projectId, meeting, projects, select, openWorkspace}: Props) {
  const project = state.projects.find(item => item.id === projectId);
  const workspace = translate("ワークスペース");
  const meetings = translate("ミーティング");
  function list(id:string) {
    return <>{id!==unassigned && <h3>{meetings}</h3>}<MeetingOptions meeting={meeting} key={id} api={api} state={state} id={id} select={next=>{if (next!==meeting?.id) select(next);}}/></>;
  }
  function contents() {
    return <>
      <h3>{translate(state.projects.length ? "プロジェクト" : "ミーティング")}</h3>
      {!!state.projects.length && <ProjectQuery revision={state.libraryRevision} load={()=>api.projectActivity({})}>{activity=>{
        const populated=new Set(activity.filter(item=>item.count>0).map(item=>item.id));
        return state.projects.map(item=>{
          const icon=<ProjectMark appearance={item.appearance}/>;
          const label=projectLabel(item.name);
          const open=()=>projects(item.id);
          const current=item.id===project?.id;
          if (!populated.has(item.id)) return <button key={item.id} className="row" aria-current={current} onClick={open}>
            {icon}<bdi className="truncate">{label}</bdi>
          </button>;
          return <Crumb key={item.id} nested triggerClass="row" menuClass="crumb-menu"
            current={current} navigate={open} icon={icon} label={label} title={meetings}>
            {()=>list(item.id)}
          </Crumb>;
        });
      }}</ProjectQuery>}
      {list(unassigned)}
    </>;
  }
  const workspaceRow=<Crumb nested triggerClass="row" menuClass="crumb-menu" icon={<LayoutGrid/>} label={workspace} title={workspace} navigate={openWorkspace}>
    {contents}
  </Crumb>;
  return <nav className="breadcrumbs" aria-label={translate("パンくず")}>
    <Crumb triggerClass="path" menuClass="crumb-menu" icon={<LayoutGrid/>} label={workspace} title={workspace} navigate={openWorkspace}>
      {()=><><h3>{workspace}</h3>{state.projects.length ? workspaceRow : <ProjectQuery revision={state.libraryRevision}
        load={()=>api.projectMeetings({id:unassigned,offset:0})}>{({items})=>items.length ? workspaceRow :
          <button className="row" onClick={openWorkspace}><LayoutGrid/>{workspace}</button>}
      </ProjectQuery>}</>}
    </Crumb>
    {project && <>
      <span aria-hidden>/</span>
      <Crumb triggerClass="path" menuClass="crumb-menu" icon={<ProjectMark appearance={project.appearance}/>}
        title={translate("プロジェクト")} label={projectLabel(project.name)} navigate={()=>projects(project.id)}>
        {contents}
      </Crumb>
    </>}
    {meeting && <>
      <span aria-hidden>/</span>
      <Crumb triggerClass="path" menuClass="crumb-menu" icon={<FileText/>} label={meeting.title.trim() || translate("新しいミーティング")} title={meetings}>
        {project ? ()=>list(project.id) : contents}
      </Crumb>
    </>}
  </nav>;
}
