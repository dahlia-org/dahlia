import { searchableLabels } from "./meeting-labels";
import type { Database } from "bun:sqlite";
import { sidebarPageSize, type SearchPage } from "../contract/library";
import { tagKey } from "../contract/meeting-labels";
import { searchFacetLimit, type ProjectFilter, type TagLookup } from "../contract/search";

function checkedList(values: string[] = [], length: number) {
  if (!Array.isArray(values) || values.length > searchFacetLimit ||
      values.some(value => typeof value !== "string" || !value.trim() || value.length > length || /[\0\r\n]/.test(value))) {
    throw new Error("検索条件を確認してください。");
  }
  return values;
}

export function projectSelection({project, projects}: ProjectFilter) {
  if (project !== undefined && projects !== undefined) throw new Error("検索条件を確認してください。");
  const ids = checkedList(project === undefined ? projects : [project], 1024);
  return ids.length ? JSON.stringify(ids) : "";
}

export function selectedTagKeys(tags?: string[]) {
  return new Set(checkedList(tags, 120).map(tagKey));
}

export function hasSelectedTag(encoded: string | null, keys: Set<string>) {
  return encoded !== null && searchableLabels(encoded).tags.some(tag => keys.has(tagKey(tag)));
}

export async function searchTags(db: Database, workspace: string, input: TagLookup, signal?: AbortSignal): Promise<SearchPage<string>> {
  if (!input || typeof input !== "object" || ("exact" in input) === ("query" in input) ||
      "exact" in input && !Array.isArray(input.exact) || input.trash !== undefined && typeof input.trash !== "boolean") {
    throw new Error("検索条件を確認してください。");
  }
  const exact = "exact" in input ? selectedTagKeys(input.exact) : undefined;
  const query = "query" in input ? input.query : "";
  if (typeof query !== "string" || query.length > 120 || /[\0\r\n]/.test(query)) throw new Error("検索条件を確認してください。");
  const term = tagKey(query);
  const labels = db.query<{position:number; tags:string}, [string,number,number]>(`SELECT l.rowid position,l.tags
    FROM meeting_labels l JOIN meetings m ON m.id=l.meeting LEFT JOIN meeting_info i ON i.meeting=m.id
    WHERE m.workspace=? AND coalesce(i.trashed,0)=? AND l.rowid<? ORDER BY l.rowid DESC LIMIT 32`);
  const found = new Map<string, string>();
  let before = Number.MAX_SAFE_INTEGER;
  let start = performance.now();
  while (!exact || exact.size > found.size) {
    signal?.throwIfAborted();
    const rows = labels.all(workspace, Number(!!input.trash), before);
    for (const row of rows) {
      before = row.position;
      for (const tag of searchableLabels(row.tags).tags) {
        const key = tagKey(tag);
        if (found.has(key) || !(exact ? exact.has(key) : key.includes(term))) continue;
        if (found.size === sidebarPageSize) return {items: [...found.values()], more: true};
        found.set(key, tag);
      }
    }
    if (rows.length < 32) break;
    if (performance.now() - start >= 4) {
      await Bun.sleep(0);
      start = performance.now();
    }
  }
  return {items: [...found.values()], more: false};
}
