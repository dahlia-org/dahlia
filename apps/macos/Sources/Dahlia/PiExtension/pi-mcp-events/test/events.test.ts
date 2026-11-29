import assert from "node:assert/strict";
import { test } from "node:test";
import { createEvents, EVENTS_EXTENSION } from "../events.ts";
import { withElicitation } from "../../pi-mcp-elicitation/elicitation.ts";

const SUBSCRIPTION_ID = "io.modelcontextprotocol/subscriptionId";
const settle = () => new Promise((resolve) => setImmediate(resolve));

/** A connected server the test plays: it answers `server/discover` and records everything else. */
function setup(extensions: object = { [EVENTS_EXTENSION]: {} }, options: { discover?: boolean; elicitation?: boolean } = {}) {
  const sent: any[] = [];
  let deliver: (message: any) => void = () => {};
  const closeListeners = new Set<() => void>();
  const disconnect = () => { for (const listener of closeListeners) listener(); };
  const inner = {
    start: async () => {},
    send: async (message: any) => {
      sent.push(message);
      if (message.method === "server/discover" && options.discover !== false) deliver({ jsonrpc: "2.0", id: message.id, result: { capabilities: { extensions } } });
    },
    close: async () => disconnect(),
    onMessage: (listener: any) => { deliver = listener; return () => {}; },
    onError: () => () => {},
    onClose: (listener: () => void) => { closeListeners.add(listener); return () => closeListeners.delete(listener); },
  };
  const events = createEvents();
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
  return { events, transport, sent, received, deliver, notify, subscribe, disconnect: () => disconnect() };
}

const event = (n: number) => ({ eventId: `e${n}`, name: "transcript.segment.finalized", timestamp: "t", data: { text: `text ${n}` }, cursor: `seg_${n}` });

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
  assert.deepEqual({ ...polls()[0].params, _meta: undefined }, { name: "email.received", arguments: { from: "a" }, cursor: "c0", _meta: undefined });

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
  const { events, transport, sent, deliver, notify } = setup(undefined, { elicitation: true });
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
  const { events, transport, sent, notify } = setup(undefined, { elicitation: true });
  await transport.send({ jsonrpc: "2.0", method: "notifications/initialized" });
  const caller = new AbortController();
  const opening = events.subscribe("dahlia", "x", {}, null, caller.signal);
  await settle();
  const wireID = sent.at(-1).id;
  notify(wireID, "active", { cursor: null });
  const id = await opening;
  for (const deadline of deadlines) deadline.abort();
  caller.abort();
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
