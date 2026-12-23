import { useEffect, useState, type RefObject } from "react";
import type { Client, State } from "../../contract/api";
import type { Filter, LibraryResults } from "../../contract/library";
import { searchTerms } from "../../contract/search";
import { useChatSearch } from "../chat/useChatSearch";
import { requestError, translate } from "../language";
import { availableScopes, currentScope, pageFor, type Scope, type SearchLocation } from "./sidebar-scopes";

export function useSidebarSearch(api: Client, changes: EventTarget, state: State | undefined, selecting: boolean,
  session: RefObject<SearchLocation>, mode:"directory"|"search") {
  const [location, setLocation] = useState(() => session.current);
  const {filter, preferred} = location;
  const [result, setResult] = useState<LibraryResults>();
  const [error, setError] = useState("");
  const scopes = availableScopes(filter, selecting);
  const chats = useChatSearch(api, {surface: "sidebar", query: scopes.includes("chats") ? filter.query! : "",
    project: filter.project, projects: filter.projects, from: filter.from, until: filter.until}, changes);
  const scope = currentScope(scopes, preferred, result, !!chats.items.length);
  const paging = pageFor(scope, filter, result);

  useEffect(() => { session.current = location; }, [location, session]);

  function update(patch: Filter, clear = false) {
    const next = {...clear ? {} : filter, offset: 0, imageOffset: 0, projectOffset: 0, ...patch};
    const keep = !clear && preferred && availableScopes(next, false).includes(preferred) && next.query?.trim();
    setResult(undefined);
    setError("");
    setLocation({filter: next, preferred: keep ? preferred : undefined});
  }

  function choose(preferred: Scope) { setLocation({filter, preferred}); }

  function move(direction: -1 | 1) {
    if (!paging) return;
    const {offset, key, size} = paging;
    setResult(undefined);
    setError("");
    setLocation({filter: {...filter, [key]: Math.max(0, offset + direction * size)}, preferred: scope});
  }

  useEffect(() => {
    if (!state) return;
    let cancelled = false;
    const timer = setTimeout(() => {
      if (filter.from != null && filter.until != null && filter.from >= filter.until) {
        setError(translate("終了日は開始日以降にしてください。"));
        return;
      }
      try { searchTerms(filter.query ?? ""); }
      catch { setError(translate("検索語は16個以内にしてください。")); return; }
      api.search({...filter, surface: mode==="search" ? "sidebar" : undefined}).then(page => {
        if (!cancelled) { setResult(page); setError(""); }
      }).catch(reason => { if (!cancelled) setError(requestError(reason)); });
    }, filter.query && !filter.offset && !filter.projectOffset && !filter.imageOffset ? 180 : 0);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [api, filter, mode, state?.libraryRevision, filter.query ? state?.searchRevision : undefined]);

  return {filter, result, error, setError, scopes, scope, choose, update, chats, paging, move};
}
