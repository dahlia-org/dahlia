import { CalendarDays, Folder, ListX, Repeat2, Star, Tag, Trash2, X } from "lucide-react";
import type { ReactNode } from "react";
import type { Filter, Project } from "../../contract/library";
import { language, projectLabel, translate } from "../language";
import { ProjectMark } from "../projects/ProjectMark";
import { currentPreset, presetNames } from "./search-dates";
import { selectedProjects } from "./search-qualifiers";

type Chip = {key: string; icon: ReactNode; label: string; remove: Filter};

function dateLabel({from, until}: Filter) {
  const preset = currentPreset({from, until});
  if (preset) return translate(presetNames[preset]);
  const format = new Intl.DateTimeFormat(language(), {year: "numeric", month: "short", day: "numeric"});
  if (from == null) return translate("{0} まで", format.format(until! - 1));
  if (until == null) return translate("{0} から", format.format(from));
  if (from >= until) return translate("期間を確認");
  return format.formatRange(from, until - 1);
}

function chips(filter: Filter, projects: Project[]) {
  const items: Chip[] = [];
  if (filter.trash) items.push({key: "trash", icon: <Trash2/>, label: translate("ゴミ箱"), remove: {trash: false}});
  if (filter.favorite) items.push({key: "favorite", icon: <Star/>, label: translate("お気に入り"), remove: {favorite: false}});
  if (filter.series) items.push({key: "series", icon: <Repeat2/>, label: translate("定期予定"), remove: {series: undefined}});
  if (filter.from != null || filter.until != null) {
    items.push({key: "date", icon: <CalendarDays/>, label: dateLabel(filter), remove: {from: undefined, until: undefined}});
  }
  const ids = selectedProjects(filter);
  for (const id of ids) {
    const project = projects.find(entry => entry.id === id);
    items.push({key: `project:${id}`, icon: project ? <ProjectMark appearance={project.appearance}/> : <Folder/>,
      label: project ? projectLabel(project.name) : translate("削除されたプロジェクト"), remove: {project: undefined, projects: ids.filter(item => item !== id)}});
  }
  for (const tag of filter.tags ?? []) {
    items.push({key: `tag:${tag}`, icon: <Tag/>, label: tag, remove: {tags: filter.tags!.filter(item => item !== tag)}});
  }
  return items;
}

type Props = {filter: Filter; projects: Project[]; update: (patch: Filter, clear?: boolean) => void; focus: () => void};

export function FilterChips({filter, projects, update, focus}: Props) {
  const items = chips(filter, projects);
  if (!items.length) return null;
  const clear = translate("絞り込みを解除");
  return <div className="active-filters" role="group" aria-label={translate("適用中の条件")}>
    <div className="filter-chips">
      {items.map(({key, icon, label, remove}) => {
        const title = translate("{0} の絞り込みを解除", label);
        return <button type="button" className="filter-tag" key={key} aria-description={title} aria-label={items.length === 1 ? clear : title}
          onClick={() => { update(remove); focus(); }}>{icon}<bdi className="truncate">{label}</bdi><X aria-hidden/></button>;
      })}
    </div>
    {items.length > 1 && <button className="clear-filters" type="button" aria-label={clear}
      onClick={() => { update({query: filter.query}, true); focus(); }}><ListX aria-hidden/></button>}
  </div>;
}
