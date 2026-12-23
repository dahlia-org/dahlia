// MCP Events (`io.modelcontextprotocol/events`, SEP-3415, beta), push and poll delivery, as a wrapper around any MCP
// transport. It needs nothing from Pi. The wrapper sends its own `events/*` requests on the connection the MCP client already
// holds, and keeps their replies and the `notifications/events/*` messages away from that client.
import { randomUUID } from "node:crypto";

export const EVENTS_EXTENSION = "io.modelcontextprotocol/events";
const SUBSCRIPTION_ID = "io.modelcontextprotocol/subscriptionId";
// Events is defined for protocol 2026-07-28, which carries the version and capabilities on every request.
const META = {
  "io.modelcontextprotocol/protocolVersion": "2026-07-28",
  "io.modelcontextprotocol/clientCapabilities": { extensions: { [EVENTS_EXTENSION]: {} } },
};
const REQUEST_TIMEOUT_MS = 30_000;
// A server's nextPollMs is a recommendation; the floor keeps a misbehaving server from inducing a tight loop.
const POLL_FLOOR_MS = 1000;
const POLL_DEFAULT_MS = 30_000;
// Push cannot pause: overflow ends visibly so the reader can recover from the last accepted cursor.
const MAX_UNREAD = 1000;
const METHOD_NOT_FOUND = -32601;
const UNSUPPORTED = -32026;
// InvalidParams, NotFound, Forbidden, Unsupported: a poll that fails with one of these will not succeed later.
const TERMINAL = new Set([-32602, -32023, -32024, UNSUPPORTED]);

type Message = {
  jsonrpc: "2.0";
  id?: string | number;
  method?: string;
  params?: any;
  result?: any;
  error?: { code: number; message: string; data?: any };
};

/** What a subscription hands to its reader, in arrival order. */
export type EventItem =
  | { type: "event"; eventId: string; name: string; timestamp: string; data: unknown; cursor: string | null }
  /** Delivery restarted from another position: events were skipped, or the server sends its sequence again. */
  | { type: "truncated" }
  /** A failure the server recovers from; the subscription stays open. */
  | { type: "error"; error: unknown }
  /** The subscription is over. */
  | { type: "ended"; reason: string; error?: unknown };

type Subscription = {
  server: string;
  cursor: string | null;
  items: { item: EventItem; bytes: number }[];
  unreadBytes: number;
  ended: boolean;
  controller: AbortController;
  wake?: () => void;
  cancel: () => void;
};

type Channel = {
  request(method: string, params: object, signal?: AbortSignal): Promise<any>;
  open(subscription: Subscription, params: object, signal?: AbortSignal): Promise<void>;
  supported?: Promise<boolean>;
  subscriptions: Set<Subscription>;
};

export function createEvents({ maxSubscriptions = Infinity, maxUnreadBytes = Infinity, maxPageBytes = Infinity } = {}) {
  if (maxPageBytes < 160) throw new RangeError("The page must fit a termination notice.");
  const itemBytes = (item: EventItem) => Number.isFinite(maxPageBytes) || Number.isFinite(maxUnreadBytes)
    ? Buffer.byteLength(JSON.stringify(item)) + 1 : 0;
  // The live connection of each server, once its MCP client has initialized it.
  const channels = new Map<string, Channel>();
  const subscriptions = new Map<string, Subscription>();
  const lifetime = new AbortController();
  let subscriptionLifetime = new AbortController();

  const end = (subscription: Subscription, reason: string, error?: unknown) => {
    if (subscription.ended) return;
    subscription.ended = true;
    subscription.cancel();
    const item: EventItem = { type: "ended", reason, ...(error === undefined ? {} : { error }) };
    let bytes = itemBytes(item);
    if (error !== undefined && (bytes > maxPageBytes || subscription.unreadBytes + bytes > maxUnreadBytes)) {
      delete item.error;
      bytes = itemBytes(item);
    }
    subscription.items.push({ item, bytes });
    subscription.unreadBytes += bytes;
    subscription.wake?.();
  };

  const enqueue = (subscription: Subscription, item: EventItem) => {
    if (subscription.ended) return false;
    const bytes = itemBytes(item);
    if (bytes > maxPageBytes) {
      end(subscription, "Event exceeds the read size limit. The oversized event was not delivered.");
      return false;
    }
    if (subscription.items.length >= MAX_UNREAD || subscription.unreadBytes + bytes > maxUnreadBytes) {
      end(subscription, "Unread event limit reached. Read the queued items, then subscribe again from the returned cursor.");
      return false;
    }
    subscription.items.push({ item, bytes });
    subscription.unreadBytes += bytes;
    subscription.wake?.();
    return true;
  };

  const acceptsCursor = (subscription: Subscription, cursor: unknown) => {
    if (cursor == null || (typeof cursor === "string" && (!Number.isFinite(maxPageBytes) || cursor.length <= 4096))) return true;
    end(subscription, "Invalid event cursor. Delivery stopped before advancing.");
    return false;
  };

  const receive = (subscription: Subscription, kind: string, params: any) => {
    if (subscription.ended || !acceptsCursor(subscription, params?.cursor)) return;
    if (kind === "active" && params?.truncated) {
      if (!enqueue(subscription, { type: "truncated" })) return;
      subscription.cursor = null;
    } else if (kind === "event") {
      const { eventId, name, timestamp, data, cursor = null } = params;
      if (!enqueue(subscription, { type: "event", eventId, name, timestamp, data, cursor })) return;
    } else if (kind === "error") {
      if (!enqueue(subscription, { type: "error", error: params?.error })) return;
    } else if (kind === "terminated") {
      return end(subscription, "The server terminated the subscription.", params?.error);
    }
    if ("cursor" in (params ?? {})) subscription.cursor = params.cursor;
  };

  /** Wraps an MCP transport so `events/*` can run on its connection. */
  function wrap(inner: any, server: string) {
    const listeners = new Set<(message: Message) => void>();
    const pending = new Map<string | number, { resolve: (result: any) => void; reject: (error: Error) => void }>();
    const streams = new Map<string | number, Subscription>();
    const discoveries = new Map<string | number, { signal?: AbortSignal }>();
    let closed = false;

    // The caller owns delivery. Settling this waiter only detaches the setup deadline and caller signal.
    const call = (id: string, method: string, params: object, delivery: AbortController, signal?: AbortSignal, onAbort?: () => void) =>
      new Promise<any>((resolve, reject) => {
        const limit = AbortSignal.any([AbortSignal.timeout(REQUEST_TIMEOUT_MS), delivery.signal, ...(signal ? [signal] : [])]);
        const settle = (finish: () => void) => {
          limit.removeEventListener("abort", aborted);
          pending.delete(id);
          finish();
        };
        const aborted = () => settle(() => {
          onAbort?.();
          delivery.abort();
          reject(new Error(`MCP server "${server}" did not answer ${method}.`));
        });
        if (limit.aborted) return aborted();
        limit.addEventListener("abort", aborted, { once: true });
        pending.set(id, { resolve: (result) => settle(() => resolve(result)), reject: (error) => settle(() => reject(error)) });
        inner.send({ jsonrpc: "2.0", id, method, params: { ...params, _meta: META } }, { signal: delivery.signal }).catch((error: Error) => {
          const waiter = pending.get(id);
          if (waiter) waiter.reject(error);
          else {
            const subscription = streams.get(id);
            if (subscription) end(subscription, "The stream request failed.", error.message);
          }
        });
      });

    const channel: Channel = {
      subscriptions: new Set(),
      async request(method, params, signal) {
        const delivery = new AbortController();
        try {
          return await call(randomUUID(), method, params, delivery, signal);
        } finally {
          delivery.abort();
        }
      },
      // The stream's request stays open: an error reply refuses the subscription, the first `active` confirms it.
      async open(subscription, params, signal) {
        const id = randomUUID();
        const cancel = () => {
          const active = streams.delete(id);
          // Let elicitation map the current wire ID before aborting its request ownership.
          if (active) void inner.send({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: id } }).catch(() => {});
          subscription.controller.abort();
        };
        subscription.cancel = cancel;
        streams.set(id, subscription);
        try {
          await call(id, "events/stream", params, subscription.controller, signal, cancel);
        } catch (error) {
          streams.delete(id);
          subscription.controller.abort();
          throw error;
        }
      },
    };

    inner.onMessage((message: Message) => {
      if (message.method?.startsWith("notifications/events/")) {
        const id = message.params?._meta?.[SUBSCRIPTION_ID];
        const subscription = streams.get(id);
        const kind = message.method.slice("notifications/events/".length);
        if (subscription) receive(subscription, kind, message.params);
        if (kind === "active") pending.get(id)?.resolve(undefined);
        return;
      }
      if (message.method === undefined && message.id !== undefined) {
        const discovery = discoveries.get(message.id);
        if (discovery) {
          discoveries.delete(message.id);
          if (!closed && !lifetime.signal.aborted && !discovery.signal?.aborted && !message.error
            && message.result?.supportedVersions?.includes("2026-07-28") && message.result?.capabilities) {
            channel.supported = Promise.resolve(EVENTS_EXTENSION in (message.result.capabilities.extensions ?? {}));
            channels.set(server, channel);
          }
        }
        const waiter = pending.get(message.id);
        const subscription = streams.get(message.id);
        if (waiter) {
          if (message.error) {
            const { code, message: text, data } = message.error;
            waiter.reject(Object.assign(new Error(`${text} (${code})${data ? `: ${JSON.stringify(data)}` : ""}`), { code }));
          } else if (subscription) {
            waiter.reject(new Error(`MCP server "${server}" closed the stream before confirming it.`));
          } else {
            waiter.resolve(message.result);
          }
          return;
        }
        if (subscription) {
          // The final frame of a stream the server closed.
          streams.delete(message.id);
          return end(subscription, "The server closed the stream.", message.error);
        }
      }
      for (const listener of listeners) listener(message);
    });

    inner.onClose(() => {
      closed = true;
      discoveries.clear();
      if (channels.get(server) === channel) channels.delete(server);
      for (const waiter of [...pending.values()]) waiter.reject(new Error(`The connection to MCP server "${server}" closed.`));
      for (const subscription of channel.subscriptions) end(subscription, "The connection to the server closed. Subscribe again to continue.");
      channel.subscriptions.clear();
      streams.clear();
    });

    return {
      sendsHeaders: inner.sendsHeaders,
      start: () => inner.start(),
      send(message: Message, options?: any) {
        // Legacy connects with initialized; stateless connects with a successful server/discover response.
        if (!closed && message.method === "notifications/initialized") channels.set(server, channel);
        if (message.method === "server/discover" && message.id !== undefined) discoveries.set(message.id, { signal: options?.signal });
        return inner.send(message, options).catch((error: Error) => {
          if (message.method === "server/discover" && message.id !== undefined) discoveries.delete(message.id);
          throw error;
        });
      },
      close: () => inner.close(),
      onMessage(listener: (message: Message) => void) {
        listeners.add(listener);
        return () => listeners.delete(listener);
      },
      onError: (listener: (error: Error) => void) => inner.onError(listener),
      onClose: (listener: () => void) => inner.onClose(listener),
      setProtocolVersion: (version: string) => inner.setProtocolVersion?.(version),
    };
  }

  /** A client must not send `events/*` to a server that has not advertised the extension. */
  const channelOf = async (server: string, signal?: AbortSignal) => {
    const channel = channels.get(server);
    if (!channel) throw new Error(`MCP server "${server}" is not connected.`);
    channel.supported ??= channel.request("server/discover", {}, signal)
      .then((result) => EVENTS_EXTENSION in (result?.capabilities?.extensions ?? {}))
      .catch((error) => { channel.supported = undefined; throw error; });
    if (!(await channel.supported)) throw new Error(`MCP server "${server}" does not offer MCP Events.`);
    return channel;
  };

  /** Poll delivery: the first poll opens the subscription, and a loop keeps polling at the pace the server asks for. */
  const startPolling = async (channel: Channel, subscription: Subscription, params: object, signal?: AbortSignal) => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    let stopped = false;
    let failing = false;
    subscription.cancel = () => {
      stopped = true;
      clearTimeout(timer);
      subscription.controller.abort();
    };
    const poll = async (signal?: AbortSignal) => {
      // Reserve one slot for a possible truncated marker so every compliant batch fits and advances its cursor.
      const maxEvents = MAX_UNREAD - subscription.items.length - 1;
      if (maxEvents < 1) return POLL_DEFAULT_MS;
      const result = await channel.request("events/poll", { ...params, cursor: subscription.cursor, maxEvents },
        AbortSignal.any([subscription.controller.signal, ...(signal ? [signal] : [])]));
      if (stopped || subscription.ended) return 0;
      const batch: any[] = result?.events ?? [];
      const cursor = result?.cursor ?? null;
      if (!acceptsCursor(subscription, cursor)) return 0;
      if (result?.truncated) {
        if (!enqueue(subscription, { type: "truncated" })) return 0;
        subscription.cursor = null;
      }
      for (const [index, { eventId, name, timestamp, data }] of batch.entries()) {
        // A poll's cursor is the position after its whole batch, so only the last event can carry it.
        if (!enqueue(subscription, { type: "event", eventId, name, timestamp, data, cursor: index === batch.length - 1 ? cursor : null })) return 0;
      }
      subscription.cursor = cursor;
      if (result?.truncated || batch.length > 0) subscription.wake?.();
      return result?.hasMore ? 0 : Math.max(result?.nextPollMs ?? POLL_DEFAULT_MS, POLL_FLOOR_MS);
    };
    const schedule = (delay: number) => {
      timer = setTimeout(async () => {
        let next = POLL_DEFAULT_MS;
        try {
          next = await poll();
          failing = false;
        } catch (error: any) {
          if (stopped) return;
          if (TERMINAL.has(error.code)) return end(subscription, "The server ended the subscription.", error.message);
          if (channels.get(subscription.server) !== channel) {
            return end(subscription, "The connection to the server closed. Subscribe again to continue.");
          }
          // Only the first failure of a run is worth the reader's attention.
          if (!failing) {
            failing = true;
            enqueue(subscription, { type: "error", error: error.message });
          }
        }
        if (!stopped) schedule(next);
      }, delay);
    };
    const first = await poll(signal);
    if (!stopped) schedule(first);
  };

  return {
    wrap,

    /** The server's event types (`events/list`); `nextCursor` in the result continues the list. */
    async list(server: string, cursor?: string, signal?: AbortSignal) {
      signal = AbortSignal.any([lifetime.signal, ...(signal ? [signal] : [])]);
      const channel = await channelOf(server, signal);
      return channel.request("events/list", cursor === undefined ? {} : { cursor }, signal);
    },

    /** Subscribes by push, or by poll when the server does not offer push for the event, and returns the ID to read with. */
    async subscribe(server: string, name: string, args: object = {}, cursor: string | null = null, signal?: AbortSignal) {
      const controller = new AbortController();
      signal = AbortSignal.any([lifetime.signal, subscriptionLifetime.signal, ...(signal ? [signal] : [])]);
      const channel = await channelOf(server, signal);
      if (signal.aborted) throw new Error(`MCP server "${server}" did not answer events/stream.`);
      if (subscriptions.size >= maxSubscriptions) throw new Error("Subscription limit reached. Unsubscribe first.");
      const subscription: Subscription = { server, cursor, items: [], unreadBytes: 0, ended: false, controller, cancel: () => controller.abort() };
      const id = randomUUID();
      subscriptions.set(id, subscription);
      channel.subscriptions.add(subscription);
      try {
        try {
          await channel.open(subscription, { name, arguments: args, cursor }, signal);
        } catch (error: any) {
          if (subscription.ended || (error.code !== UNSUPPORTED && error.code !== METHOD_NOT_FOUND)) throw error;
          subscription.controller = new AbortController();
          await startPolling(channel, subscription, { name, arguments: args }, signal);
        }
        if (signal.aborted) throw new Error(`MCP server "${server}" did not answer the subscription request.`);
      } catch (error) {
        subscription.cancel();
        channel.subscriptions.delete(subscription);
        subscriptions.delete(id);
        throw error;
      }
      return id;
    },

    /** Takes what arrived, oldest first, waiting up to `waitMs` when nothing has. */
    async read(id: string, options: { waitMs?: number; limit?: number; signal?: AbortSignal } = {}) {
      const subscription = subscriptions.get(id);
      if (!subscription) throw new Error("Unknown subscription. It was cancelled, or it ended and its last items were read.");
      const { waitMs = 0, limit = 50, signal } = options;
      if (subscription.wake) throw new Error("A read is already waiting for this subscription.");
      if (subscription.items.length === 0 && waitMs > 0 && !signal?.aborted) {
        await new Promise<void>((resolve) => {
          const timer = setTimeout(done, waitMs);
          function done() {
            clearTimeout(timer);
            signal?.removeEventListener("abort", done);
            subscription.wake = undefined;
            resolve();
          }
          subscription.wake = done;
          signal?.addEventListener("abort", done, { once: true });
        });
      }
      signal?.throwIfAborted();
      const items: EventItem[] = [];
      let pageBytes = 0;
      for (const { item, bytes } of subscription.items) {
        if (items.length === limit || pageBytes + bytes > maxPageBytes) break;
        items.push(item);
        pageBytes += bytes;
      }
      subscription.items.splice(0, items.length);
      subscription.unreadBytes -= pageBytes;
      const more = subscription.items.length > 0;
      if (subscription.ended && !more) {
        subscriptions.delete(id);
        channels.get(subscription.server)?.subscriptions.delete(subscription);
      }
      // With items left to read, the position to resume from is the last event read, not the stream's.
      return { items, more, ...(more ? {} : { cursor: subscription.cursor }) };
    },

    unsubscribe(id: string) {
      const subscription = subscriptions.get(id);
      if (!subscription) return false;
      subscriptions.delete(id);
      channels.get(subscription.server)?.subscriptions.delete(subscription);
      if (!subscription.ended) subscription.cancel();
      subscription.ended = true;
      subscription.items = [];
      subscription.wake?.();
      return true;
    },

    /** Ends this batch of subscriptions, including openings, while keeping the MCP connections usable. */
    cancelSubscriptions() {
      subscriptionLifetime.abort();
      subscriptionLifetime = new AbortController();
      for (const id of [...subscriptions.keys()]) this.unsubscribe(id);
    },

    closeAll() {
      lifetime.abort();
      this.cancelSubscriptions();
    },
  };
}
