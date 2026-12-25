import { FolderPlus, Pencil, Pin, PinOff, SquarePen, ChevronLeft } from "lucide-react";
import { useState } from "react";
import type { Client, State } from "../../contract/api";
import { unassigned, type Project } from "../../contract/library";
import { projectLabel, translate } from "../language";
import type { ProjectPlace } from "../navigation";
import { ProjectBrowser } from "./ProjectBrowser";
import { ProjectCatalog } from "./ProjectCatalog";
import { ProjectEditor } from "./ProjectEditor";
import { ProjectMark } from "./ProjectMark";

type Props = {
  api: Pick<Client, "project" | "removeProject" | "pinProject" | "projectActivity" | "projectMonth" | "projectMeetings">;
  state: Pick<State, "projects" | "libraryRevision" | "workspace">;
  place: ProjectPlace;
  change: (view: ProjectPlace) => void;
  projects: (id?: string) => void;
  select: (id: string) => void;
  create: (id: string) => void;
  act: (request: Promise<void>) => Promise<void>;
};

export function Projects({api, state, place, change, projects, select, create, act}: Props) {
  const [editor, setEditor] = useState<{project?: Project}>();
  const project = place.id === unassigned ? {id:unassigned, name:translate("未分類"), instructions:""} : state.projects.find(item => item.id === place.id);
  const close = () => setEditor(undefined);
  function done(id?: string) {
    close();
    if (!id || !editor?.project) projects(id);
  }
  function actions(item: Project) {
    const pin = translate(item.pinned ? "プロジェクトの固定を解除" : "プロジェクトを固定");
    return <div className="actions project-actions">
      <button className="quiet" aria-label={pin} aria-pressed={!!item.pinned}
        onClick={() => act(api.pinProject({id: item.id, pinned: !item.pinned}))}>
        {item.pinned ? <PinOff/> : <Pin/>}
      </button>
      <button className="quiet" aria-label={translate("プロジェクトを編集")}
        onClick={() => setEditor({project: item})}><Pencil/></button>
      <button className={place.id ? "primary" : "quiet"}
        aria-label={translate("このプロジェクトに会議を作成")} onClick={() => create(item.id)}>
        <SquarePen/>{place.id && <span>{translate("新しいミーティング")}</span>}
      </button>
    </div>;
  }
  return <section className="panel details library projects" aria-label={translate("プロジェクト")}>
    {place.id && <button className="quiet project-back" onClick={() => projects()}><ChevronLeft/>{translate("すべてのプロジェクト")}</button>}
    <header>
      <h2 className="project-heading">{project && <ProjectMark appearance={project.appearance}/>}
        <bdi>{project ? projectLabel(project.id === unassigned ? null : project.name) : translate("プロジェクト")}</bdi>
      </h2>
      {project && place.id !== unassigned ? actions(project) : !place.id && <div className="actions">
        <button onClick={() => projects(unassigned)}>{translate("未分類")}</button>
        <button className="primary" onClick={() => setEditor({})}>
          <FolderPlus/>{translate("新規プロジェクト")}</button>
      </div>}
    </header>
    {project ? <ProjectBrowser api={api} revision={state.libraryRevision} project={project} workspace={state.workspace}
      place={place} change={change} select={select}/> : place.id ? <p role="status">{translate("削除されたプロジェクトです。")}</p> :
      <ProjectCatalog api={api} revision={state.libraryRevision} projects={state.projects} actions={actions}
        open={projects} place={place} change={change}/>}
    {editor && <ProjectEditor api={api} project={editor.project} close={close} done={done}/>}
  </section>;
}
