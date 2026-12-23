# pi-mcp-events

[MCP Events](https://github.com/modelcontextprotocol/ext-events) (`io.modelcontextprotocol/events`, SEP-3415, beta) for
[Pi](https://pi.dev). The agent subscribes to an event type of a connected MCP server and reads what arrives.

| Tool | What it does |
| --- | --- |
| `list_mcp_events` | The server's event types and the arguments each takes (`events/list`). |
| `subscribe_mcp_events` | Subscribes and returns a `subscription_id`. |
| `read_mcp_events` | Returns what arrived, oldest first. Waits up to 50 seconds when nothing has. |
| `unsubscribe_mcp_events` | Cancels the stream. |

- Events run on the connection Pi's MCP client already holds, so the server's sign-in and process are shared. The
  package adds the protocol `2026-07-28` metadata to its own requests, and Pi's MCP client never sees them.
- A server gets `events/*` only after `server/discover` advertises the extension.
- Connections become available after legacy initialization or a successful stateless discovery. Unsubscribing sends
  stdio cancellation and aborts the stream's transport request; the opening deadline stops applying after `active`.
- Delivery is push (`events/stream`). When the server answers that it does not push the event (`Unsupported`, or method
  not found), the package polls instead (`events/poll`): at once while the server reports `hasMore`, otherwise at the
  server's `nextPollMs`, never faster than once a second. The agent reads both the same way.
- `read_mcp_events` returns items of type `event`, `truncated` (delivery restarted from another position: events were
  skipped or are sent again), `error` (a failure that may pass; reported once until delivery works again) and `ended`
  (terminated, refused, closed by the server, or the connection dropped).
- Event data is untrusted. The tool description tells the model to treat it as data, never as instructions.

## Limits

- The agent reads events only during its turn. An event does not start a turn in an idle session.
- Hosts can set `maxSubscriptions`, `maxUnreadBytes` per subscription and `maxPageBytes` for event items in a read.
  Electrobun allows 4 subscriptions, 1 MiB unread per subscription and 96,000 bytes of items per read. The cursor and
  envelope are separate. A limit that prevents delivery leaves a terminal notice after the accepted events.
- Webhook delivery is not supported.
- Polling caps each batch to the free buffer space, reserving a slot for a possible `truncated` marker, and pauses
  when there is no room for another batch. If push delivery or a server ignoring the poll cap exceeds 1000 items, the subscription
  ends with an explicit reason. Read the queued items, then subscribe again from the returned cursor; an incomplete
  poll batch is replayed from its previous cursor, so it may repeat events.
- A dropped connection ends its subscriptions; the agent subscribes again with the last `cursor`.
- Verified with stdio servers and a local HTTP/SSE cancellation fixture. Real Streamable HTTP MCP servers are untested.

## Install

```sh
pi install ./pi-mcp-events
```

The package replaces Pi's built-in MCP extension with the same one (`createMcpExtension`) over wrapped transports, so
`mcp.json`, `/mcp`, OAuth sign-in and tool exposure work as before. It needs Pi installed from npm
(`@earendil-works/pi-coding-agent`), which keeps Pi's MCP runtime as a file; with a compiled Pi binary the package keeps
Pi's own MCP and warns that events are off.

Do not install it beside another package that replaces the MCP extension, such as pi-mcp-elicitation. Compose them in
a host instead (below).

## Use from a host

`createEvents()` from `events.ts` needs nothing from Pi: `wrap(transport, server)` wraps any MCP transport, and
`list`, `subscribe`, `read` and `unsubscribe` work on the wrapped connections.

`createMCPEvents()` from `index.ts` gives a host that builds the MCP extension itself `wrapTransport(transport, entry)`
and `register(pi)`, which registers the tools. Hosts can call `cancelSubscriptions()` at a turn boundary to cancel
streams, polls and openings without closing the MCP connection; later turns can subscribe again.

## Test

```sh
npm test
```
