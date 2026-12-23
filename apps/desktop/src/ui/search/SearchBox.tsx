import { useState, type KeyboardEvent, type RefObject } from "react";
import { Search } from "lucide-react";
import type { Client, State } from "../../contract/api";
import type { Filter } from "../../contract/library";
import { translate } from "../language";
import { FilterChips } from "./FilterChips";
import { SearchFilters } from "./SearchFilters";
import { useSearchCommit } from "./useSearchCommit";
import { SearchScopes } from "./SidebarResults";
import type { useSidebarSearch } from "./useSidebarSearch";
import "./filters.css";

type Props = {
  api: Client; state?: State; lookup: ReturnType<typeof useSidebarSearch>; update: (patch: Filter, clear?: boolean) => void;
  search: RefObject<HTMLInputElement | null>; results: RefObject<HTMLElement | null>;
};

function resultButtons(results: HTMLElement | null) {
  return results?.querySelectorAll<HTMLButtonElement>("button.row:not(.quiet):enabled");
}

export function openResultShortcut(event: KeyboardEvent, results: HTMLElement | null) {
  if (!event.metaKey || event.altKey || event.ctrlKey || event.shiftKey || event.repeat || event.defaultPrevented ||
      event.nativeEvent.isComposing || event.keyCode === 229 || !/^[1-9]$/.test(event.key) ||
      !(event.target as HTMLElement).closest("#search, .search-scopes, #search-results")) return;
  event.preventDefault();
  resultButtons(results)?.[Number(event.key) - 1]?.click();
}

export function SearchBox({api, state, lookup, update, search, results}: Props) {
  const {filter} = lookup;
  const [composition, compose] = useState<string>();
  const composing = composition !== undefined;
  const focus = () => search.current?.focus();
  const {error, submit, cancel} = useSearchCommit(api, lookup, state?.projects, composing, update, () => {
    if (document.activeElement === search.current) resultButtons(results.current)?.[0]?.click();
  });

  return <>
    <div className="search-field">
      <Search aria-hidden/><input ref={search} type="search" id="search" aria-controls="search-results" aria-label={translate("全文検索")}
        placeholder={translate("すべてを検索")} maxLength={256} spellCheck={false} autoComplete="off"
        aria-description={translate("project:名前、tag:タグ、after:日付、before:日付 で絞り込み。⌘1〜9 で結果を開きます。")}
        value={composition ?? filter.query ?? ""}
        onBlur={cancel}
        onCompositionStart={event => compose(event.currentTarget.value)}
        onCompositionEnd={event => { compose(undefined); update({query: event.currentTarget.value}); }}
        onChange={event => composing ? compose(event.target.value) : update({query: event.target.value})}
        onKeyDown={event => {
          if (composing || event.nativeEvent.isComposing || event.keyCode === 229 || event.metaKey || event.altKey || event.shiftKey || event.ctrlKey) return;
          if (event.key === "ArrowDown") { event.preventDefault(); resultButtons(results.current)?.[0]?.focus(); }
          if (event.key === "Escape") cancel();
          if (event.key === "Enter" && !event.repeat) { event.preventDefault(); submit(); }
        }}/>
      <SearchFilters api={api} state={state} filter={filter} update={update} focus={focus}/>
    </div>
    {error && <p role="alert">{error}</p>}
    <FilterChips filter={filter} projects={state?.projects ?? []} update={update} focus={focus}/>
    <SearchScopes search={lookup} focus={focus}/>
  </>;
}
