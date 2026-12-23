import { useCallback, useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import type { DictionaryOperation, DictionaryRequests, DictionaryStatus } from "../../contract/search-dictionary";

export function useSearchDictionaries(api: RequestClient<DictionaryRequests>) {
  const [status, setStatus] = useState<DictionaryStatus>();
  const [error, setError] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const [starting, setStarting] = useState(false);
  const sequence = useRef(0);
  const progress = status?.progress;
  const running = progress?.task?.state === "running";
  const watching = running || !!progress && (progress.unavailable || progress.remaining > progress.failed);

  const load = useCallback(async (refresh = false) => {
    const request = ++sequence.current;
    setError(false);
    setRefreshing(refresh);
    try {
      const result = await api.searchDictionaries({});
      if (request !== sequence.current) return;
      setStatus(result);
      if (refresh) {
        const catalog = await api.refreshSearchCatalog({});
        if (request === sequence.current) setStatus(previous => previous && {...previous, ...catalog});
      }
    } catch {
      if (request === sequence.current) setError(true);
    } finally {
      if (request === sequence.current) setRefreshing(false);
    }
  }, [api]);

  useEffect(() => {
    void load(true);
    return () => { sequence.current++; };
  }, [load]);

  useEffect(() => {
    if (!watching || error) return;
    let disposed = false;
    let timer: ReturnType<typeof setTimeout>;
    async function poll() {
      try {
        const next = await api.searchIndexProgress({});
        if (disposed) return;
        if (running && next.task?.state !== "running") return void load();
        setStatus(previous => previous && {...previous, progress: next});
        timer = setTimeout(poll, next.unavailable && !running ? 5000 : 400);
      } catch { if (!disposed) setError(true); }
    }
    timer = setTimeout(poll, 250);
    return () => { disposed = true; clearTimeout(timer); };
  }, [api, load, running, watching, error, status?.progress.task?.run, status?.revision]);

  async function change(operation: DictionaryOperation, system?: string | null) {
    if (!status || running || starting) return;
    setStarting(true);
    setError(false);
    const run = crypto.randomUUID();
    try {
      await api.changeSearchDictionary({operation, system, run, revision: status.revision});
      await load();
    } catch { setError(true); }
    finally { setStarting(false); }
  }

  function cancel() {
    const run = progress?.task?.run;
    if (run) void api.cancelSearchDictionary({run}).catch(() => setError(true));
  }

  function reveal() { void api.showSearchDictionary({}).catch(() => setError(true)); }
  return {status, error, refreshing, busy: running || starting, change, cancel, refresh: () => load(true), reveal};
}
