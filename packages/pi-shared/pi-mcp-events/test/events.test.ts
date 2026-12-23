import assert from "node:assert/strict";
import { test } from "node:test";
import { createEvents, EVENTS_EXTENSION } from "../events.ts";
import { withElicitation } from "../../pi-mcp-elicitation/elicitation.ts";

const SUBSCRIPTION_ID = "io.modelcontextprotocol/subscriptionId";
const settle = () => new Promise((resolve) => setImmediate(resolve));

/** A connected server the test plays: it answers `server/discover` and records everything else. */
function setup(extensions: object = { [EVENTS_EXTENSION]: {} }, options: { discover?: boolean; elicitation?: boolean; streamFailure?: Promise<void>; limits?: Parameters<typeof createEvents>[0] } = {}) {
  const sent: any[] = [];
  const signals = new Map<string, AbortSignal>();
  let deliver: (message: any) => void = () => {};
  const closeListeners = new Set<() => void>();
  const disconnect = () => { for (const listener of closeListeners) listener(); };
  const inner = {
    sendsHeaders: true,
    start: async () => {},
    send: async (message: any, sendOptions?: { signal?: AbortSignal }) => {
      sent.push(message);
      if (message.id !== undefined && sendOptions?.signal) signals.set(message.id, sendOptions.signal);
      if (message.method === "server/discover" && options.discover !== false) deliver({ jsonrpc: "2.0", id: message.id, result: { capabilities: { extensions } } });
      if (message.method === "events/stream") return options.streamFailure;
    },
    close: async () => disconnect(),
    onMessage: (listener: any) => { deliver = listener; return () => {}; },
    onError: () => () => {},
    onClose: (listener: () => void) => { closeListeners.add(listener); return () => closeListeners.delete(listener); },
  };
  const events = createEvents(options.limits);
  const transport = events.wrap(options.elicitation
    ? withElicitation(inner, "dahlia", { open: async () => true, finished: async () => true }, () => {})
    : inner, "dahlia");
  const received: any[] = [];
  transport.onMessage((message: any) => received.push(message));
  const notify = (id: string, kind: string, params: object = {}) =>
    deliver({ jsonrpc: "2.0", method: `notifications/events/${kind}`, params: { ...params, _meta: { [SUBSCRIPTION_ID]: id } } });
  const subscribe = async (cursor: string | null = null) => {
    const opening = events.subscribe("dahlia", "transcript.segment.finalized", { meeting_id: "mtg_1" }, cursor);
    await settle();
    const request = sent.findLast((message) => message.method === "events/stream");
    notify(request.id, "active", { cursor, truncated: false, heartbeatMs: 30000 });
    return { id: await opening, request };
  };
  return { events, transport, sent, signals, received, deliver, notify, subscribe, disconnect: () => disconnect() };
}

const event = (n: number) => ({ eventId: `e${n}`, name: "transcript.segment.finalized", timestamp: "t", data: { text: `text ${n}` }, cursor: `seg_${n}` });

test("bounded reads retain the next event and reject over-capacity opens, unread bytes, oversized events and cursors", async () => {
  const limits = { maxSubscriptions: 1, maxUnreadBytes: 500, maxPageBytes: 220 };
  const { events, transport, subscribe, notify } = setup(undefined, { limits });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  await assert.rejects(events.subscribe("dahlia", "x"), /limit reached/);
  for (let index = 1; index <= 3; index++) notify(request.id, "event", { ...event(index), data: "あ".repeat(20) });
  const first = await events.read(id);
  assert.deepEqual(first.items.map(item => item.type), ["event"]);
  assert.equal(first.more, true);
  const second = await events.read(id);
  assert.deepEqual(second.items.map(item => item.type), ["event"]);
  assert.equal(second.more, true);
  const final = await events.read(id);
  assert.equal(final.items[0]?.type, "ended");
  assert.equal(final.cursor, "seg_2");
  for (const invalid of [{ data: "あ".repeat(100) }, { cursor: "x".repeat(4097) }]) {
    const active = await subscribe("prior");
    notify(active.request.id, "event", { ...event(1), ...invalid });
    const page = await events.read(active.id);
    assert.equal(page.items[0]?.type, "ended");
    assert.equal(page.cursor, "prior");
  }
  events.closeAll();
});

test("HTTP wrappers preserve header checks, bound terminal data and never replay a stale cursor after truncation", async () => {
  const { events, transport, subscribe, notify } = setup(undefined, { elicitation: true, limits: { maxPageBytes: 220 } });
  assert.equal(transport.sendsHeaders, true);
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe("old");
  notify(request.id, "active", { truncated: true });
  notify(request.id, "terminated", { error: "あ".repeat(1000) });
  const page = await events.read(id);
  assert.deepEqual(page.items.map(item => item.type), ["truncated", "ended"]);
  assert.ok(Buffer.byteLength(JSON.stringify(page.items)) <= 220);
  assert.equal(page.cursor, null);
  events.closeAll();
});

test("a terminal error that fits a page cannot bypass the unread byte budget", async () => {
  const { events, transport, subscribe, notify } = setup(undefined, { limits: { maxPageBytes: 600, maxUnreadBytes: 280 } });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  notify(request.id, "event", event(1));
  notify(request.id, "terminated", { error: "語".repeat(60) });
  const page = await events.read(id);
  assert.deepEqual(page.items.map(item => item.type), ["event", "ended"]);
  assert.ok(!("error" in page.items[1]));
  assert.equal(page.cursor, "seg_1");
  events.closeAll();
});

test("a cancelled waiting read never consumes data, and a second waiter cannot replace it", async () => {
  const { events, transport, subscribe, notify } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  const controller = new AbortController();
  const reading = events.read(id, { waitMs: 5000, signal: controller.signal });
  await assert.rejects(events.read(id), /already waiting/);
  controller.abort();
  notify(request.id, "event", event(1));
  await assert.rejects(reading, { name: "AbortError" });
  assert.equal((await events.read(id)).items[0]?.type, "event");
  events.closeAll();
});

test("nothing is sent before the MCP client has initialized the connection", async () => {
  const { events, transport, sent } = setup();
  await assert.rejects(events.list("dahlia"), /not connected/);
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const listing = events.list("dahlia");
  await settle();
  assert.equal(sent.at(-1).method, "events/list");
  assert.equal(sent.at(-1).params._meta["io.modelcontextprotocol/protocolVersion"], "2026-07-28");
  assert.ok(EVENTS_EXTENSION in sent.at(-1).params._meta["io.modelcontextprotocol/clientCapabilities"].extensions);
  void listing.catch(() => {});
});

test("a server that does not advertise the extension gets no events request", async () => {
  const { events, transport, sent } = setup({});
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  await assert.rejects(events.subscribe("dahlia", "x"), /does not offer MCP Events/);
  assert.ok(!sent.some((message) => message.method?.startsWith("events/")));
});

test("events are read in order, and the MCP client sees none of it", async () => {
  const { events, transport, sent, received, deliver, notify, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  assert.deepEqual(request.params.arguments, { meeting_id: "mtg_1" });
  assert.equal(request.params.cursor, null);

  notify(request.id, "event", event(1));
  notify(request.id, "event", event(2));
  notify(request.id, "heartbeat", { cursor: "seg_2" });
  notify(request.id, "error", { error: { code: -32603, message: "UpstreamError" } });
  const first = await events.read(id, { limit: 2 });
  assert.deepEqual(first.items.map((item: any) => item.cursor), ["seg_1", "seg_2"]);
  assert.equal(first.more, true);
  assert.equal("cursor" in first, false);
  const second = await events.read(id);
  assert.deepEqual(second, { items: [{ type: "error", error: { code: -32603, message: "UpstreamError" } }], more: false, cursor: "seg_2" });

  // A read with nothing to return waits for the next arrival.
  const waiting = events.read(id, { waitMs: 5000 });
  notify(request.id, "event", event(3));
  assert.equal((await waiting).items.length, 1);
  assert.deepEqual(await events.read(id, { waitMs: 1 }), { items: [], more: false, cursor: "seg_3" });

  // Other traffic still reaches the client.
  deliver({ jsonrpc: "2.0", id: 7, result: {} });
  deliver({ jsonrpc: "2.0", method: "notifications/tools/list_changed" });
  assert.deepEqual(received.map((message) => message.id ?? message.method), [7, "notifications/tools/list_changed"]);

  assert.equal(events.unsubscribe(id), true);
  assert.deepEqual(sent.at(-1), { jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: request.id } });
  await assert.rejects(events.read(id), /Unknown subscription/);
});

test("a restarted sequence is marked where it happened", async () => {
  const { events, transport, notify, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  notify(request.id, "event", event(1));
  notify(request.id, "active", { cursor: null, truncated: true, heartbeatMs: 30000 });
  notify(request.id, "event", event(9));
  const { items } = await events.read(id);
  assert.deepEqual(items.map((item: any) => item.type === "event" ? item.eventId : item.type), ["e1", "truncated", "e9"]);
});

test("a refused subscription fails with the server's error", async () => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "transcript.segment.finalized", {});
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32602, message: "meeting_id is required" } });
  await assert.rejects(opening, /meeting_id is required \(-32602\)/);
});

test("termination and a closed connection end the subscription", async () => {
  const { events, transport, notify, subscribe, disconnect } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const terminated = await subscribe();
  notify(terminated.request.id, "terminated", { error: { code: -32023, message: "NotFound" } });
  const { items } = await events.read(terminated.id);
  assert.equal(items[0].type, "ended");
  assert.deepEqual((items[0] as any).error, { code: -32023, message: "NotFound" });
  await assert.rejects(events.read(terminated.id), /Unknown subscription/);

  const open = await subscribe("seg_1");
  assert.equal(open.request.params.cursor, "seg_1");
  disconnect();
  assert.match(((await events.read(open.id)).items[0] as any).reason, /connection to the server closed/);
  await assert.rejects(events.list("dahlia"), /not connected/);
});

test("an event the server does not push is polled at the pace the server asks for", async (t) => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "email.received", { from: "a" }, "c0");
  await settle();
  assert.equal(sent.at(-1).method, "events/stream");
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported", data: { feature: "deliveryMode" } } });
  await settle();
  const polls = () => sent.filter((message) => message.method === "events/poll");
  const answer = (result: object) => deliver({ jsonrpc: "2.0", id: polls().at(-1).id, result });
  assert.deepEqual({ ...polls()[0].params, _meta: undefined }, { name: "email.received", arguments: { from: "a" }, cursor: "c0", maxEvents: 999, _meta: undefined });

  t.mock.timers.enable({ apis: ["setTimeout"] });
  // A partial batch is followed at once; its cursor belongs to the last event.
  answer({ events: [event(1), event(2)], cursor: "c2", truncated: true, hasMore: true, nextPollMs: 60000 });
  const id = await opening;
  t.mock.timers.tick(0);
  assert.equal(polls().length, 2);
  assert.equal(polls()[1].params.cursor, "c2");
  answer({ events: [], cursor: "c3", hasMore: false, nextPollMs: 5 });
  await settle();
  const read = await events.read(id);
  assert.deepEqual(read.items.map((item: any) => item.type === "event" ? item.cursor : item.type), ["truncated", null, "c2"]);
  assert.equal(read.cursor, "c3");

  // The server's interval is floored at one second.
  t.mock.timers.tick(999);
  assert.equal(polls().length, 2);
  t.mock.timers.tick(1);
  assert.equal(polls().length, 3);

  // A failure that may pass is reported once; a refusal ends the subscription.
  deliver({ jsonrpc: "2.0", id: polls().at(-1).id, error: { code: -32603, message: "UpstreamError" } });
  await settle();
  t.mock.timers.tick(30000);
  deliver({ jsonrpc: "2.0", id: polls().at(-1).id, error: { code: -32603, message: "UpstreamError" } });
  await settle();
  t.mock.timers.tick(30000);
  deliver({ jsonrpc: "2.0", id: polls().at(-1).id, error: { code: -32024, message: "Forbidden" } });
  await settle();
  assert.deepEqual((await events.read(id)).items.map((item) => item.type), ["error", "ended"]);
  t.mock.timers.tick(60000);
  assert.equal(polls().length, 5);
});

test("unsubscribing stops the poll loop", async (t) => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "email.received");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32601, message: "Method not found" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [], cursor: null, nextPollMs: 1000 } });
  assert.equal(events.unsubscribe(await opening), true);
  t.mock.timers.tick(5000);
  assert.equal(sent.filter((message) => message.method === "events/poll").length, 1);
});

test("push overflow preserves queued events and the last accepted cursor, then cancels", async () => {
  const { events, transport, sent, notify, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  for (let n = 1; n <= 1002; n++) notify(request.id, "event", event(n));
  const read = await events.read(id, { limit: 2000 });
  assert.equal(read.items.length, 1001);
  assert.equal(read.items[999].type, "event");
  assert.equal(read.items[1000].type, "ended");
  assert.equal(read.cursor, "seg_1000");
  assert.equal(sent.at(-1).params.requestId, request.id);
  await assert.rejects(events.read(id), /Unknown subscription/);
});

test("poll overflow keeps the previous batch cursor for replay", async (t) => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "email.received", {}, "c0");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: Array.from({ length: 1001 }, (_, i) => event(i)), cursor: "c1001", hasMore: true } });
  const read = await events.read(await opening, { limit: 2000 });
  assert.equal(read.items.length, 1001);
  assert.equal(read.items.at(-1)?.type, "ended");
  assert.equal(read.cursor, "c0");
  t.mock.timers.tick(60000);
  assert.equal(sent.filter((message) => message.method === "events/poll").length, 1);
});

test("stream events and cancellation retain correlation after repeated elicitation retries", async () => {
  const { events, transport, sent, signals, deliver, notify } = setup(undefined, { elicitation: true });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  const originalID = sent.at(-1).id;
  for (let attempt = 0; attempt < 2; attempt++) {
    deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32042, message: "Sign in", data: {
      elicitations: [{ mode: "url", elicitationId: "e1", url: "https://example.com/sign-in" }],
    } } });
    await settle();
    assert.notEqual(sent.at(-1).id, originalID);
  }
  const wireID = sent.at(-1).id;
  notify(wireID, "active", { cursor: null });
  const id = await opening;
  notify(wireID, "event", event(1));
  assert.equal((await events.read(id)).items[0].type, "event");
  events.unsubscribe(id);
  assert.equal(sent.at(-1).method, "notifications/cancelled");
  assert.equal(sent.at(-1).params.requestId, wireID);
  assert.equal(signals.get(wireID)!.aborted, true);
});

test("disconnect ends poll subscriptions without waiting for their next poll", async (t) => {
  const { events, transport, sent, deliver, disconnect } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [], cursor: "c1", nextPollMs: 3600000 } });
  const id = await opening;
  const reading = events.read(id, { waitMs: 5000 });
  disconnect();
  assert.equal((await reading).items[0].type, "ended");
  t.mock.timers.tick(3600000);
  assert.equal(sent.filter((message) => message.method === "events/poll").length, 1);
});

test("shutdown cancels opening subscriptions and cannot publish a late opening", async () => {
  const { events, transport, sent, notify } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  const wireID = sent.at(-1).id;
  events.closeAll();
  notify(wireID, "active", { cursor: null });
  await assert.rejects(opening, /did not answer/);
  assert.equal(sent.at(-1).method, "notifications/cancelled");
  assert.equal(sent.at(-1).params.requestId, wireID);
  await assert.rejects(events.subscribe("dahlia", "x"), /did not answer/);
});

test("unsubscribing an in-flight poll discards its result and stops scheduling", async (t) => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [], cursor: "c1", nextPollMs: 1000 } });
  const id = await opening;
  t.mock.timers.tick(1000);
  const pollID = sent.at(-1).id;
  assert.equal(sent.at(-1).method, "events/poll");
  events.unsubscribe(id);
  deliver({ jsonrpc: "2.0", id: pollID, result: { events: [event(2)], cursor: "c2", hasMore: true } });
  await settle();
  t.mock.timers.tick(60000);
  assert.equal(sent.filter((message) => message.method === "events/poll").length, 2);
  await assert.rejects(events.read(id), /Unknown subscription/);
});

test("failed or cancelled discovery can be retried on the same connection", async () => {
  for (const failure of ["cancel", "error"]) {
    const { events, transport, sent, deliver } = setup(undefined, { discover: false });
    await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
    const controller = new AbortController();
    const first = events.list("dahlia", undefined, controller.signal);
    if (failure === "cancel") controller.abort();
    else deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32603, message: "Temporary failure" } });
    await assert.rejects(first);
    const second = events.list("dahlia");
    assert.equal(sent.filter((message) => message.method === "server/discover").length, 2);
    deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { capabilities: { extensions: { [EVENTS_EXTENSION]: {} } } } });
    await settle();
    assert.equal(sent.at(-1).method, "events/list");
    deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [] } });
    assert.deepEqual(await second, { events: [] });
  }
});

test("unsubscribe releases a waiting reader", async () => {
  const { events, transport, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id } = await subscribe();
  const reading = events.read(id, { waitMs: 5000 });
  events.unsubscribe(id);
  assert.deepEqual((await reading).items, []);
});

test("an active stream outlives its setup deadline and caller signal", async (t) => {
  const deadlines: AbortController[] = [];
  t.mock.method(AbortSignal, "timeout", () => {
    const controller = new AbortController();
    deadlines.push(controller);
    return controller.signal;
  });
  const { events, transport, sent, signals, notify } = setup(undefined, { elicitation: true });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const caller = new AbortController();
  const opening = events.subscribe("dahlia", "x", {}, null, caller.signal);
  await settle();
  const wireID = sent.at(-1).id;
  notify(wireID, "active", { cursor: null });
  const id = await opening;
  for (const deadline of deadlines) deadline.abort();
  caller.abort();
  assert.equal(signals.get(wireID)!.aborted, false);
  assert.ok(!sent.some((message) => message.method === "notifications/cancelled"));
  notify(wireID, "event", event(1));
  assert.equal((await events.read(id)).items[0].type, "event");
  events.unsubscribe(id);
  assert.equal(sent.at(-1).method, "notifications/cancelled");
  assert.equal(sent.at(-1).params.requestId, wireID);
});

test("the setup deadline still cancels a stream that never becomes active", async (t) => {
  const deadlines: AbortController[] = [];
  t.mock.method(AbortSignal, "timeout", () => {
    const controller = new AbortController();
    deadlines.push(controller);
    return controller.signal;
  });
  const { events, transport, sent } = setup(undefined, { elicitation: true });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  const wireID = sent.at(-1).id;
  deadlines.at(-1)!.abort();
  await assert.rejects(opening, /did not answer/);
  assert.equal(sent.at(-1).method, "notifications/cancelled");
  assert.equal(sent.at(-1).params.requestId, wireID);
});

test("successful stateless discovery exposes the channel without initialized", async () => {
  const { events, transport, sent, received, deliver, notify, subscribe } = setup(undefined, { discover: false });
  await transport.send({ jsonrpc: "2.0", id: "discovery", method: "server/discover" });
  await assert.rejects(events.list("dahlia"), /not connected/);
  deliver({ jsonrpc: "2.0", id: "discovery", result: {
    supportedVersions: ["2026-07-28"], capabilities: { extensions: { [EVENTS_EXTENSION]: {} } },
  } });
  assert.equal(received.at(-1).id, "discovery");
  const listing = events.list("dahlia");
  await settle();
  assert.equal(sent.at(-1).method, "events/list");
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [] } });
  await listing;
  const { id, request } = await subscribe();
  notify(request.id, "event", event(1));
  assert.equal((await events.read(id)).items[0].type, "event");
  events.unsubscribe(id);
});

test("failed, incompatible, cancelled and disconnected discovery cannot expose a channel", async () => {
  for (const state of ["failed", "incompatible", "cancelled", "closed"]) {
    const { events, transport, deliver, disconnect } = setup(undefined, { discover: false });
    const controller = new AbortController();
    await transport.send({ jsonrpc: "2.0", id: "discovery", method: "server/discover" }, { signal: controller.signal });
    if (state === "cancelled") controller.abort();
    if (state === "closed") disconnect();
    deliver({ jsonrpc: "2.0", id: "discovery", ...(state === "failed"
      ? { error: { code: -32603, message: "Failed" } }
      : { result: { supportedVersions: [state === "incompatible" ? "2025-06-18" : "2026-07-28"], capabilities: { extensions: { [EVENTS_EXTENSION]: {} } } } }) });
    await assert.rejects(events.list("dahlia"), /not connected/);
  }
});

test("every subscription termination aborts the active transport send signal", async () => {
  for (const reason of ["unsubscribe", "disconnect", "shutdown", "terminated", "complete", "overflow"]) {
    const { events, transport, sent, signals, deliver, notify, subscribe, disconnect } = setup(undefined, { elicitation: true });
    await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
    const { id, request } = await subscribe();
    const signal = signals.get(request.id)!;
    assert.equal(signal.aborted, false);
    if (reason === "unsubscribe") events.unsubscribe(id);
    if (reason === "disconnect") disconnect();
    if (reason === "shutdown") events.closeAll();
    if (reason === "terminated") notify(request.id, "terminated");
    if (reason === "complete") deliver({ jsonrpc: "2.0", id: request.id, result: {} });
    if (reason === "overflow") for (let n = 0; n < 1001; n++) notify(request.id, "event", event(n));
    assert.equal(signal.aborted, true, reason);
    if (reason === "unsubscribe") assert.equal(sent.at(-1).params.requestId, request.id);
  }
});

test("poll requests fit the remaining buffer and advance beyond a large server default", async (t) => {
  const { events, transport, sent, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x", {}, "0");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const answer = () => {
    const poll = sent.at(-1);
    assert.equal(poll.method, "events/poll");
    const start = Number(poll.params.cursor);
    const end = Math.min(start + (poll.params.maxEvents ?? 1500), 1500);
    deliver({ jsonrpc: "2.0", id: poll.id, result: {
      events: Array.from({ length: end - start }, (_, i) => event(start + i + 1)),
      cursor: String(end), truncated: true, hasMore: end < 1500,
    } });
  };
  assert.equal(sent.at(-1).params.maxEvents, 999);
  answer();
  const id = await opening;
  t.mock.timers.tick(0); // Full buffer pauses polling, even with hasMore.
  const first = await events.read(id, { limit: 600 });
  t.mock.timers.tick(30000);
  assert.equal(sent.at(-1).params.maxEvents, 599);
  assert.equal(sent.at(-1).params.cursor, "999");
  answer();
  await settle();
  const second = await events.read(id, { limit: 2000 });
  assert.equal([...first.items, ...second.items].filter((item) => item.type === "event").length, 1500);
  assert.ok([...first.items, ...second.items].every((item) => item.type !== "ended"));
  assert.equal(second.cursor, "1500");
  events.unsubscribe(id);
});

test("unsubscribing closes a stateless HTTP SSE response", { timeout: 5000 }, async (t) => {
  const { createServer } = await import("node:http");
  let onMessage = (_message: any) => {};
  let streamClosed = () => {};
  const closed = new Promise<void>((resolve) => { streamClosed = resolve; });
  const server = createServer(async (request, response) => {
    const chunks = [];
    for await (const chunk of request) chunks.push(chunk);
    const message = JSON.parse(Buffer.concat(chunks).toString());
    if (message.method === "events/stream") {
      response.writeHead(200, { "content-type": "text/event-stream" });
      response.write(`data: ${JSON.stringify({ jsonrpc: "2.0", method: "notifications/events/active", params: {
        cursor: null, _meta: { [SUBSCRIPTION_ID]: message.id },
      } })}\n\n`);
      response.once("close", streamClosed);
    } else {
      response.writeHead(200, { "content-type": "application/json" });
      response.end(JSON.stringify({ jsonrpc: "2.0", id: message.id, result: {
        supportedVersions: ["2026-07-28"], capabilities: { extensions: { [EVENTS_EXTENSION]: {} } },
      } }));
    }
  });
  const events = createEvents();
  t.after(async () => {
    events.closeAll();
    server.closeAllConnections();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const address = server.address() as { port: number };
  const inner = {
    start: async () => {}, close: async () => {},
    onMessage: (listener: any) => { onMessage = listener; return () => {}; },
    onError: () => () => {}, onClose: () => () => {},
    send: async (message: any, { signal }: { signal?: AbortSignal } = {}) => {
      if (message.method === "notifications/cancelled") return; // Stateless HTTP ignores this notification.
      const response = await fetch(`http://127.0.0.1:${address.port}`, { method: "POST", body: JSON.stringify(message), signal });
      if (message.method === "events/stream") {
        const reader = response.body!.getReader();
        const first = await reader.read();
        onMessage(JSON.parse(new TextDecoder().decode(first.value).slice("data: ".length).trim()));
        void reader.read().catch(() => {});
      } else onMessage(await response.json());
    },
  };
  const transport = events.wrap(withElicitation(inner, "http", { open: async () => true, finished: async () => true }, () => {}), "http");
  await transport.send({ jsonrpc: "2.0", id: "discover", method: "server/discover" });
  const id = await events.subscribe("http", "x");
  assert.equal(events.unsubscribe(id), true);
  await closed;
});

test("a transport send failure after active visibly ends the subscription", async () => {
  let fail = (_error: Error) => {};
  const streamFailure = new Promise<void>((_resolve, reject) => { fail = reject; });
  const { events, transport, signals, subscribe } = setup(undefined, { elicitation: true, streamFailure });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  const reading = events.read(id, { waitMs: 5000 });
  fail(new Error("Request failed"));
  assert.equal((await reading).items[0].type, "ended");
  assert.equal(signals.get(request.id)!.aborted, true);
});


test("cancelling subscriptions ends reads and streams but permits a fresh subscription on the same connection", async () => {
  const { events, transport, sent, signals, notify, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const { id, request } = await subscribe();
  const reading = events.read(id, { waitMs: 50000 });
  events.cancelSubscriptions();
  assert.equal(signals.get(request.id)!.aborted, true);
  assert.ok(sent.some((message) => message.method === "notifications/cancelled" && message.params.requestId === request.id));
  assert.deepEqual((await reading).items, []);
  notify(request.id, "event", event(1));
  await assert.rejects(events.read(id), /Unknown subscription/);
  const fresh = await subscribe();
  notify(fresh.request.id, "event", event(2));
  assert.equal((await events.read(fresh.id)).items[0].type, "event");
  events.closeAll();
});

test("cancelling subscriptions rejects late openings without closing the session", async () => {
  const { events, transport, sent, signals, notify, subscribe } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  const wireID = sent.at(-1).id;
  events.cancelSubscriptions();
  notify(wireID, "active", { cursor: null });
  await assert.rejects(opening, /did not answer/);
  assert.equal(signals.get(wireID)!.aborted, true);
  const fresh = await subscribe();
  assert.ok(fresh.id);
  events.closeAll();
});


test("cancelling subscriptions discards a late poll result and its scheduled retries", async (t) => {
  const { events, transport, sent, signals, deliver } = setup();
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const opening = events.subscribe("dahlia", "x");
  await settle();
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, error: { code: -32026, message: "Unsupported" } });
  await settle();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  deliver({ jsonrpc: "2.0", id: sent.at(-1).id, result: { events: [], cursor: "c1", nextPollMs: 1000 } });
  const id = await opening;
  t.mock.timers.tick(1000);
  const pollID = sent.at(-1).id;
  events.cancelSubscriptions();
  assert.equal(signals.get(pollID)!.aborted, true);
  deliver({ jsonrpc: "2.0", id: pollID, result: { events: [event(2)], cursor: "c2", hasMore: true } });
  await settle();
  const count = sent.length;
  t.mock.timers.tick(60000);
  await settle();
  assert.equal(sent.length, count);
  await assert.rejects(events.read(id), /Unknown subscription/);
  events.closeAll();
});
