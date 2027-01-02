import { sidebarPageSize, type Filter, type LibraryResults, type SidebarOffsets } from "../../contract/library";

export type Scope = "meetings" | "chats" | "images" | "projects";
export type SearchFilter = Filter & SidebarOffsets;
export type SearchLocation = {filter: SearchFilter; preferred?: Scope};

export function availableScopes(filter: Filter, selecting: boolean): Scope[] {
  const scopes: Scope[] = ["meetings"];
  if (!filter.query?.trim() || filter.trash || selecting) return scopes;
  if (!filter.favorite && !filter.series && !filter.tags?.length) scopes.push("chats");
  scopes.push("images");
  if (scopes.includes("chats") && !filter.project && !filter.projects?.length && filter.from == null && filter.until == null) scopes.push("projects");
  return scopes;
}

export function currentScope(scopes: Scope[], preferred: Scope | undefined, result: LibraryResults | undefined, hasChats: boolean): Scope {
  if (preferred && scopes.includes(preferred)) return preferred;
  if (!result || result.items.length) return "meetings";
  if (scopes.includes("projects") && result.projects?.items.length) return "projects";
  if (scopes.includes("images") && result.images?.items.length) return "images";
  return hasChats && scopes.includes("chats") ? "chats" : "meetings";
}

// Reset every exhausted scope together. A bulk removal can invalidate several pages at once.
export function recoverPages(filter:SearchFilter, results:LibraryResults) {
  let next=filter;
  for (const scope of ["meetings","images","projects"] as const) {
    const {key,offset,page}=pageFor(scope,filter,results)!;
    if (offset && page && !page.items.length && !page.more) next={...next,[key]:0};
  }
  return next;
}

export function pageFor(scope: Scope, filter: SearchFilter, result?: LibraryResults) {
  if (scope === "chats") return;
  const key = scope === "images" ? "imageOffset" : scope === "projects" ? "projectOffset" : "offset";
  const offset = filter[key] ?? 0;
  const size = scope === "meetings" ? 100 : sidebarPageSize;
  const page = scope === "meetings" ? result : result?.[scope];
  return {offset, size, key, page};
}
