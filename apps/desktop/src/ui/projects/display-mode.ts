import type { ProjectPlace } from "../navigation";
import { monthStart } from "./month";

const key = (workspace: string) => `project-display:${workspace}`;

export function projectPlace(workspace: string, id?: string): ProjectPlace {
  const place: ProjectPlace = {page: "projects", id};
  try {
    if (id && localStorage.getItem(key(workspace)) === "month") place.month = monthStart(Date.now());
  } catch {}
  return place;
}

export function rememberProjectMode(workspace: string, calendar: boolean) {
  try { localStorage.setItem(key(workspace), calendar ? "month" : "list"); } catch {}
}
