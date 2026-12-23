import type { Project, ProjectActivity } from "../../contract/library";
import type { ProjectPlace } from "../navigation";

export function catalogItems(projects: Project[], activity: ProjectActivity[], view: ProjectPlace, locale: string) {
  const byId = new Map(activity.map(item => [item.id, item]));
  const query = view.query?.trim().normalize("NFKC").toLowerCase();
  const direction = view.ascending ? 1 : -1;
  const names = new Intl.Collator(locale, {numeric: true, sensitivity: "base"});
  return projects.filter(item => !query || item.name.normalize("NFKC").toLowerCase().includes(query))
    .map(project => ({project, activity: byId.get(project.id)}))
    .sort((left, right) => {
      if (left.project.pinned !== right.project.pinned) return left.project.pinned ? -1 : 1;
      const name = names.compare(left.project.name, right.project.name);
      if (view.sort === "name") return direction * name;
      if (!left.activity || !right.activity) return Number(!!right.activity) - Number(!!left.activity) || name;
      return direction * (left.activity.latest - right.activity.latest) || name;
    });
}
