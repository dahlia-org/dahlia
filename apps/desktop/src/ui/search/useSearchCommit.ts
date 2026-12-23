import { useEffect, useEffectEvent, useState } from "react";
import type { Client } from "../../contract/api";
import type { Filter, Project } from "../../contract/library";
import { searchFacetLimit } from "../../contract/search";
import { requestError } from "../language";
import { qualifiers, resolveQualifiers } from "./search-qualifiers";
import type { useSidebarSearch } from "./useSidebarSearch";

type Submission = {filter: Filter; phase: "confirm" | "open"};

export function useSearchCommit(api: Pick<Client, "searchTags">, lookup: ReturnType<typeof useSidebarSearch>,
  projects: Project[] | undefined, composing: boolean, update: (patch: Filter) => void, openFirst: () => void) {
  const {filter, scope, result, error: searchError, chats} = lookup;
  const [submission, setSubmission] = useState<Submission>();
  const [error, setError] = useState("");
  const current = submission?.filter === filter ? submission : undefined;
  const opening = current?.phase === "open";
  const waiting = scope === "chats" ? chats.pending : !searchError && (!result ||
    scope === "meetings" && !result.items.length && chats.pending);
  const open = useEffectEvent(openFirst);
  const resolve = useEffectEvent((source: Filter, tokens: ReturnType<typeof qualifiers>, tags: string[]) => {
    if (source !== filter || composing) return;
    const patch = resolveQualifiers(source, tokens, projects ?? [], tags);
    if (patch) update(patch);
    else if (current?.phase === "confirm") setSubmission({filter, phase: "open"});
  });

  useEffect(() => {
    setError("");
    if (composing || opening) return;
    const tokens = qualifiers(filter.query ?? "", !!current);
    if (!tokens.length && !current) return;
    const exact = tokens.filter(token => token.name === "tag").map(token => token.value).slice(0, searchFacetLimit);
    if (!exact.length) { resolve(filter, tokens, []); return; }
    let active = true;
    api.searchTags({exact, trash: filter.trash}).then(({items}) => {
      if (active) resolve(filter, tokens, items);
    }, reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; };
  }, [api, filter, current, composing, opening]);

  useEffect(() => {
    if (submission && (!current || composing)) setSubmission(undefined);
    else if (opening && !waiting) {
      setSubmission(undefined);
      open();
    }
  }, [submission, current, composing, opening, waiting]);

  return {error, submit: () => setSubmission({filter, phase: "confirm"}), cancel: () => setSubmission(undefined)};
}
