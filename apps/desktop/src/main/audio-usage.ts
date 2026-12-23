import type { AudioUsage, DiagnosticRequests, UsageSnapshot } from "../contract/diagnostics";
import type { Handlers } from "../contract/request";

type Observe = (signal: AbortSignal, receive: (usage: AudioUsage | null) => void) => Promise<void>;
type UsageRequests = Pick<DiagnosticRequests, "startAudioUsage" | "audioUsage" | "stopAudioUsage">;
type Session = { id: string; controller: AbortController; snapshot: UsageSnapshot; lastSample: number };

function update(snapshot: UsageSnapshot, next: AudioUsage) {
  const at = Date.now();
  for (const direction of ["input", "output"] as const) {
    const previous = snapshot.current?.[direction] ?? [];
    const current = next[direction].sort();
    for (const app of new Set([...previous, ...current])) {
      const active = current.includes(app);
      if (active !== previous.includes(app)) snapshot.changes.push({at, app, direction, active, initial:!snapshot.current});
    }
  }
  snapshot.changes = snapshot.changes.slice(-100);
  snapshot.current = next;
}

export function audioUsageMonitor(observe: Observe) {
  let session: Session | undefined;
  let lease: ReturnType<typeof setTimeout> | undefined;
  let closing = false;

  function stop() {
    clearTimeout(lease);
    session?.controller.abort();
    session = undefined;
  }

  function renew() {
    clearTimeout(lease);
    lease = setTimeout(stop, 5000);
  }

  const requests: Handlers<UsageRequests> = {
    startAudioUsage({id}) {
      if (closing || typeof id !== "string" || !/^[\da-f-]{36}$/i.test(id)) throw new Error("Invalid audio session");
      stop();
      const controller = new AbortController();
      const snapshot: UsageSnapshot = { changes: [] };
      const active = {id, controller, snapshot, lastSample: performance.now()};
      session = active;
      renew();
      const fail = () => {
        if (session !== active) return;
        controller.abort();
      };
      void observe(controller.signal, next => {
        if (session !== active || controller.signal.aborted) return;
        if (!next) return fail();
        active.lastSample = performance.now();
        update(snapshot, next);
      }).then(fail, fail);
    },
    audioUsage({id}) {
      if (!session || session.id !== id) return null;
      const {snapshot, lastSample} = session;
      if (session.controller.signal.aborted || performance.now() - lastSample > 5000) {
        stop();
        return null;
      }
      renew();
      return {...snapshot};
    },
    stopAudioUsage({id}) { if (session?.id === id) stop(); },
  };
  return {requests, stop, shutdown() { closing = true; stop(); }};
}
