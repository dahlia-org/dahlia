import type { Filter, Project, SearchPage } from "../../contract/library";
import { tagKey } from "../../contract/meeting-labels";
import { normalizeSearch, searchFacetLimit } from "../../contract/search";
import { language, projectLabel, translate } from "../language-core";
import { currentPreset, presetNames } from "./search-dates";
import { selectedProjects } from "./search-qualifiers";

type Chip = {key: string; kind: "trash"|"favorite"|"series"|"date"|"project"|"tag"; project?: Project; label: string; remove: Filter};

function dateLabel({from, until}: Filter) {
  const preset = currentPreset({from, until});
  if (preset) return translate(presetNames[preset]);
  const format = new Intl.DateTimeFormat(language(), {year: "numeric", month: "short", day: "numeric"});
  if (from == null) return translate("{0} まで", format.format(until! - 1));
  if (until == null) return translate("{0} から", format.format(from));
  if (from >= until) return translate("期間を確認");
  return format.formatRange(from, until - 1);
}

export function chips(filter: Filter, projects: Project[]) {
  const items: Chip[] = [];
  if (filter.trash) items.push({key: "trash", kind: "trash", label: translate("ゴミ箱"), remove: {trash: false}});
  if (filter.favorite) items.push({key: "favorite", kind: "favorite", label: translate("お気に入り"), remove: {favorite: false}});
  if (filter.series) items.push({key: "series", kind: "series", label: translate("定期予定"), remove: {series: undefined}});
  if (filter.from != null || filter.until != null) {
    items.push({key: "date", kind: "date", label: dateLabel(filter), remove: {from: undefined, until: undefined}});
  }
  const ids = selectedProjects(filter);
  for (const id of ids) {
    const project = projects.find(entry => entry.id === id);
    items.push({key: `project:${id}`, kind: "project", project,
      label: project ? projectLabel(project.name) : translate("削除されたプロジェクト"), remove: {project: undefined, projects: ids.filter(item => item !== id)}});
  }
  for (const tag of filter.tags ?? []) {
    items.push({key: `tag:${tag}`, kind: "tag", label: tag, remove: {tags: filter.tags!.filter(item => item !== tag)}});
  }
  return items;
}

export function facetOptions(filter: Filter, projects: Project[], byTag: boolean, query: string, page?: SearchPage<string>) {
  const ids = selectedProjects(filter);
  const tags = filter.tags ?? [];
  const term = normalizeSearch(query.trim());
  const choices = byTag ? page?.items.map(name => ({id: name, name, appearance: undefined}))
    : projects.filter(project => normalizeSearch(project.name).includes(term));
  const selected = byTag ? tags : ids;
  const key = (value: string) => byTag ? tagKey(value) : value;
  const chosen = new Set(selected.map(key));
  const full = selected.length >= searchFacetLimit;
  function toggle(id: string): Filter | undefined {
    const values = chosen.has(key(id)) ? selected.filter(value => key(value) !== key(id)) : [...selected, id];
    if (values.length <= searchFacetLimit) return byTag ? {tags: values.length ? values : undefined} : {project: undefined, projects: values};
  }
  return {ids, tags, choices, checked: (id: string) => chosen.has(key(id)), full, toggle};
}

export function navigateFacets(event: Pick<KeyboardEvent,"key"|"keyCode"|"target"|"altKey"|"metaKey"|"ctrlKey"|"shiftKey"|"preventDefault"> & {currentTarget: HTMLDivElement}, composing: boolean) {
  if (composing || event.keyCode === 229 || event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;
  const rows = [...event.currentTarget.querySelectorAll<HTMLElement>("input, .facet-options button:not(:disabled)")];
  const index = rows.indexOf(event.target as HTMLElement);
  if (index < 0) return;
  if (event.key === "Enter" && index === 0) {
    event.preventDefault();
    rows[1]?.click();
  } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    rows[index + (event.key === "ArrowDown" ? 1 : -1)]?.focus();
  }
}

export function positionFilters(button: HTMLButtonElement, element: HTMLDivElement) {
  function position() {
    const anchor = button.getBoundingClientRect();
    const left = Math.min(anchor.right - element.offsetWidth, innerWidth - element.offsetWidth - 12);
    element.style.left = `${Math.max(12, left)}px`;
    element.style.top = `${Math.max(32, Math.min(anchor.bottom+10, innerHeight - element.offsetHeight - 12))}px`;
  }
  position();
  element.querySelector<HTMLButtonElement>(".filter-categories [aria-pressed=true]")?.focus({preventScroll: true});
  const observer = new ResizeObserver(position);
  observer.observe(element);
  window.addEventListener("resize", position);
  return () => { observer.disconnect(); window.removeEventListener("resize", position); };
}
