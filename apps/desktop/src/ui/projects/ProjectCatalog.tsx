import { ArrowDown, ArrowUp, Folder, Pin, Search } from "lucide-react";
import { useMemo, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import type { Project } from "../../contract/library";
import { projectLabel, language, translate } from "../language";
import type { ProjectPlace } from "../navigation";
import { date } from "../time";
import { catalogItems } from "./catalog";
import { ProjectMark } from "./ProjectMark";
import { ProjectQuery } from "./ProjectQuery";

type Props = {
  api: Pick<Client, "projectActivity">;
  revision: number;
  projects: Project[];
  open: (id: string) => void;
  actions: (project: Project) => ReactNode;
  place: ProjectPlace;
  change: (view: ProjectPlace) => void;
};

export function ProjectCatalog({api, revision, projects, place, change, open, actions}: Props) {
  const locale = language();
  const shortDate = useMemo(() => new Intl.DateTimeFormat(locale, {dateStyle: "medium"}), [locale]);
  const {sort = "latest", ascending = false} = place;
  function order(field: "name" | "latest") {
    const next = sort === field ? !ascending : field === "name";
    return <button className="quiet" aria-pressed={sort === field} aria-description={translate(next ? "昇順" : "降順")}
      onClick={() => change({...place, sort: field, ascending: next})}>
      {translate(field === "name" ? "名前" : "最近の会議")}
      {sort === field && (ascending ? <ArrowUp/> : <ArrowDown/>)}
    </button>;
  }
  if (!projects.length) return <div className="empty"><Folder/><b>{translate("関連する会議をまとめる")}</b>
    {translate("会議情報で会議の移動先を選べます。")}</div>;
  return <div className="project-catalog">
    <div className="catalog-toolbar">
      <label><Search/><input type="search" placeholder={translate("プロジェクトを検索")} aria-label={translate("プロジェクトを検索")}
        value={place.query ?? ""} onChange={event => change({...place, query: event.target.value})}/></label>
      <div role="group" aria-label={translate("並べ替え")}>{order("name")}{order("latest")}</div>
    </div>
    <ProjectQuery revision={revision} load={() => api.projectActivity({})}>{activity => {
      const items = catalogItems(projects, activity, place, locale);
      if (!items.length) return <p className="notice" role="status">{translate("一致するプロジェクトはありません。")}</p>;
      return items.map(({project, activity}) => <div key={project.id} className="catalog-item" role="group" aria-label={projectLabel(project.name)}>
        <button className="row" aria-description={projectLabel(project.name)} onClick={() => open(project.id)}>
          <ProjectMark appearance={project.appearance}/><bdi className="truncate">{projectLabel(project.name)}</bdi>
          {project.pinned && <Pin className="pin-mark" aria-label={translate("固定済み")}/>}
          <small>{translate("会議 {0} 件", activity?.count ?? 0)}</small>
          <time aria-description={activity && date(activity.latest)}>{activity ? shortDate.format(activity.latest) : "—"}</time>
        </button>
        {actions(project)}
      </div>);
    }}</ProjectQuery>
  </div>;
}
