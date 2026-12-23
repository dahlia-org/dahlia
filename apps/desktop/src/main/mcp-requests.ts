import type { Connection } from "../platform/local-socket";

type RequestID = string | number;

export class MCPRequests {
  private pending = new WeakMap<Connection, Map<RequestID, AbortController>>();

  cancel(connection: Connection, id: RequestID) {
    this.pending.get(connection)?.get(id)?.abort();
  }

  begin(connection: Connection | undefined, id: RequestID) {
    const controller = new AbortController();
    const close = () => controller.abort();
    if (!connection) return {signal:controller.signal, close};
    const requests = this.pending.get(connection) ?? new Map<RequestID, AbortController>();
    if (requests.has(id)) return;
    const signal = AbortSignal.any([connection.signal, controller.signal]);
    if (!signal.aborted) {
      this.pending.set(connection, requests);
      requests.set(id, controller);
      signal.addEventListener("abort", () => requests.delete(id), {once:true});
    }
    return {signal, close};
  }
}
