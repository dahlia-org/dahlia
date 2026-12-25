import { ArrowRight, Star } from "lucide-react";
import type { Project } from "../../contract/library";
import type { MeetingChange, SelectedMeeting } from "../../contract/meeting-selection";
import { projectLabel, translate } from "../language";
import { date } from "../time";

type Props = {
  meetings: SelectedMeeting[];
  projects: Project[];
  edits: Map<string, MeetingChange>;
  showProjects: boolean;
  preview: boolean;
};

export function ReviewRows({meetings, projects, edits, showProjects, preview}: Props) {
  const names = new Map(projects.map(project => [project.id,project.name]));
  const membership = (id:string|null) => projectLabel(id === null ? null : names.get(id) ?? "");
  return <ul className="review-rows" aria-label={translate("選択した会議")} tabIndex={0}>
    {meetings.map(row => {
      const edit = edits.get(row.id);
      return <li key={row.id}>
        <div>
          {row.favorite && <Star aria-label={translate("お気に入り")}/>}
          <bdi className="truncate">{row.title}</bdi>
          <time>{date(row.created)}</time>
        </div>
        {showProjects && <div className="review-membership">
          <bdi>{membership(row.projectId)}</bdi>
          {edit?.projectId !== undefined && <><ArrowRight aria-label={translate("変更後")}/><bdi>{membership(edit.projectId)}</bdi></>}
        </div>}
        {preview && !edit && <small>{translate("変更なし")}</small>}
      </li>;
    })}
  </ul>;
}
