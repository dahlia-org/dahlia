import { useEffect, useRef, useState } from "react";
import type { DiagnosticRequests, DiagnosticSnapshot } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";

type Client = RequestClient<Pick<DiagnosticRequests, "diagnosticLog" | "clearDiagnosticLog">>;

export function useDiagnosticLog(api: Client) {
  const [snapshot, show] = useState<DiagnosticSnapshot>();
  const [failed, report] = useState<"read" | "clear">();
  const [clearing, setClearing] = useState(false);
  const [paused, setPaused] = useState(false);
  const [reload, refresh] = useState(0);
  const requested = useRef(0);
  const revision = useRef<number | undefined>(undefined);
  useEffect(() => {
    if (clearing) return;
    let cancelled = false;
    let timer: number | undefined;
    async function read() {
      try {
        const result = await api.diagnosticLog({revision:revision.current});
        if (cancelled) return;
        if (result) {
          revision.current = result.revision;
          show(result);
        }
        report(last => last === "read" ? undefined : last);
      } catch {
        if (!cancelled) report("read");
      }
      if (!cancelled && !paused) timer = window.setTimeout(read, 1000);
    }
    if (!paused || requested.current !== reload) void read();
    requested.current = reload;
    return () => { cancelled = true; window.clearTimeout(timer); };
  }, [api, paused, clearing, reload]);

  async function clear() {
    setClearing(true);
    try {
      const result = await api.clearDiagnosticLog({});
      revision.current = result.revision;
      show(result);
      report(undefined);
    } catch { report("clear"); }
    finally { setClearing(false); }
  }

  return {snapshot, failed, paused, setPaused, refresh: () => refresh(value => value + 1), clear, clearing};
}
