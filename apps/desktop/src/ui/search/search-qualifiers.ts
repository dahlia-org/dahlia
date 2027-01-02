import type { Filter, Project } from "../../contract/library";
import { tagKey } from "../../contract/meeting-labels";
import { normalizeSearch, searchFacetLimit } from "../../contract/search";
import { dayBoundary } from "./search-dates";

type Qualifier = {name: string; value: string; start: number; end: number; syntax: "id" | "quoted" | "plain"};
type ProjectName = Pick<Project, "id" | "name">;

export function qualifiers(query: string, submit: boolean) {
  const tokens: Qualifier[] = [];
  const pattern = /(?:^|\s)((project|tag|after|before):(?:\{([^}\n]+)\}|"([^"\n]+)"|([^\s"{}]+)))(?=\s|$)/gi;
  for (const match of query.matchAll(pattern)) {
    const end = match.index + match[0].length;
    if (match[5] && !submit && end === query.length) continue;
    const name = match[2]!.toLowerCase();
    const value = (match[3] ?? match[4] ?? match[5]!).trim();
    if (!value || value.length > 120 || match[3] && name !== "project") continue;
    tokens.push({start: end - match[1]!.length, end, name, value, syntax: match[3] ? "id" : match[4] ? "quoted" : "plain"});
  }
  return tokens;
}

export function exactTags(tokens: Qualifier[]) {
  return tokens.filter(token => token.name === "tag").map(token => token.value).slice(0, searchFacetLimit);
}

function projectId({value, syntax}: Qualifier, projects: ProjectName[]) {
  if (syntax !== "quoted") {
    const id = projects.find(project => project.id.toLowerCase() === value.toLowerCase())?.id;
    if (id || syntax === "id") return id;
  }
  const name = normalizeSearch(value);
  const matches = projects.filter(project => normalizeSearch(project.name) === name);
  return matches.length === 1 ? matches[0]!.id : undefined;
}

export function selectedProjects(filter: Filter) {
  return filter.projects ?? (filter.project ? [filter.project] : []);
}

export function resolveQualifiers(filter: Filter, tokens: Qualifier[], projects: ProjectName[], tags: string[]): Filter | undefined {
  const selected = new Set(selectedProjects(filter));
  const known = new Map(tags.map(tag => [tagKey(tag), tag]));
  const chosen = new Map(filter.tags?.map(tag => [tagKey(tag), tag]));
  const query = filter.query ?? "";
  const patch: Filter = {};
  let cursor = 0, remaining = "";
  for (const token of tokens) {
    if (token.name === "project") {
      const id = projectId(token, projects);
      if (!id || selected.size >= searchFacetLimit && !selected.has(id)) continue;
      selected.add(id);
      patch.project = undefined;
      patch.projects = [...selected];
    } else if (token.name === "tag") {
      const key = tagKey(token.value);
      const tag = known.get(key) ?? chosen.get(key);
      if (!tag || chosen.size >= searchFacetLimit && !chosen.has(key)) continue;
      chosen.set(key, tag);
      patch.tags = [...chosen.values()];
    } else {
      const day = dayBoundary(token.value);
      if (day === undefined) continue;
      patch[token.name === "after" ? "from" : "until"] = day;
    }
    remaining += query.slice(cursor, token.start);
    cursor = token.end;
  }
  if (!cursor) return;
  patch.query = (remaining + query.slice(cursor)).trim().replace(/\s+/g, " ");
  return patch;
}

export function hasFilters(filter: Filter) {
  return !!(filter.trash || filter.favorite || filter.series || filter.tags?.length || selectedProjects(filter).length ||
    filter.from != null || filter.until != null);
}
