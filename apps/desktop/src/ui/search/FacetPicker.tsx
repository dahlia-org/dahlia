import { Check, Folder, Search, Tag } from "lucide-react";
import { useEffect, useState, type KeyboardEvent } from "react";
import type { Client } from "../../contract/api";
import type { Filter, Project, SearchPage } from "../../contract/library";
import { tagKey } from "../../contract/meeting-labels";
import { normalizeSearch, searchFacetLimit } from "../../contract/search";
import { requestError, projectLabel, translate } from "../language";
import { ProjectMark } from "../projects/ProjectMark";
import { selectedProjects } from "./search-qualifiers";

type Props = {
  api: Pick<Client, "searchTags">; projects: Project[]; revision?: number; filter: Filter; update: (patch: Filter) => void;
};

type TagResult = {page?: SearchPage<string>; error?: string};

function useTags({api, revision, filter: {trash}}: Props, query?: string): TagResult {
  const [result, setResult] = useState<TagResult & {query: string; trash?: boolean}>();
  useEffect(() => {
    if (query === undefined) return;
    let active = true;
    const timer = setTimeout(() => {
      api.searchTags({query, trash}).then(page => { if (active) setResult({query, trash, page}); },
        reason => { if (active) setResult({query, trash, error: requestError(reason)}); });
    }, query ? 120 : 0);
    return () => { active = false; clearTimeout(timer); };
  }, [api, query, revision, trash]);
  return result && result.query === query && result.trash === trash ? result : {};
}

function navigate(event: KeyboardEvent<HTMLDivElement>) {
  if (event.nativeEvent.isComposing || event.keyCode === 229 || event.metaKey || event.altKey || event.ctrlKey || event.shiftKey) return;
  const rows = [...event.currentTarget.querySelectorAll<HTMLElement>("input, .facet-options button:enabled")];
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

export function FacetPicker(props: Props) {
  const {filter, projects, update} = props;
  const [byTag, chooseTags] = useState(!!filter.tags?.length && !selectedProjects(filter).length);
  const [query, setQuery] = useState("");
  const {page, error} = useTags(props, byTag ? query : undefined);
  const ids = selectedProjects(filter);
  const tags = filter.tags ?? [];
  const term = normalizeSearch(query.trim());
  const choices = byTag ? page?.items.map(name => ({id: name, name, appearance: undefined}))
    : projects.filter(project => normalizeSearch(project.name).includes(term));
  const selected = byTag ? tags : ids;
  const key = (value: string) => byTag ? tagKey(value) : value;
  const chosen = new Set(selected.map(key));
  const full = selected.length >= searchFacetLimit;
  const prompt = translate(byTag ? "タグを検索" : "プロジェクトを検索");
  function toggle(id: string) {
    const values = chosen.has(key(id)) ? selected.filter(value => key(value) !== key(id)) : [...selected, id];
    if (values.length <= searchFacetLimit) update(byTag ? {tags: values.length ? values : undefined} : {project: undefined, projects: values});
  }
  return <div className="facet-picker" onKeyDown={navigate}>
    <div className="facet-switch">
      <button type="button" aria-pressed={!byTag} onClick={() => { chooseTags(false); setQuery(""); }}>
        <Folder aria-hidden/>{translate("プロジェクト")}{!!ids.length && <span>{ids.length}</span>}</button>
      <button type="button" aria-pressed={byTag} onClick={() => { chooseTags(true); setQuery(""); }}>
        <Tag aria-hidden/>{translate("タグ")}{!!tags.length && <span>{tags.length}</span>}</button>
    </div>
    <label className="facet-query"><Search aria-hidden/><input type="search" aria-label={prompt} placeholder={prompt} maxLength={120}
      value={query} onChange={event => setQuery(event.target.value)}/></label>
    <div className="facet-options" key={`${byTag}:${query}`} aria-busy={!choices && !error}>
      {choices?.map(({id, name, appearance}) => {
        const checked = chosen.has(key(id));
        const label = byTag ? name : projectLabel(name);
        return <button type="button" key={id} aria-description={label} aria-pressed={checked} disabled={!checked && full} onClick={() => toggle(id)}>
          {byTag ? <Tag aria-hidden/> : <ProjectMark appearance={appearance}/>}<bdi className="truncate">{label}</bdi>
          {checked && <Check aria-hidden/>}</button>;
      })}
      {error ? <p role="alert">{error}</p> : !choices ? <p role="status">{translate("検索中…")}</p>
        : !choices.length ? <p role="status">{translate(byTag ? "該当するタグがありません。" : "一致するプロジェクトはありません。")}</p>
        : byTag && page?.more && <p>{translate("続きはタグ名で絞り込めます。")}</p>}
    </div>
    {full && <p role="status">{translate("各条件は{0}件まで選べます。", searchFacetLimit)}</p>}
  </div>;
}
