# One meeting per subscription

With protocol `2026-07-28` send the protocol version and client capabilities in `params._meta` on each request. Check the events extension via `server/discover`. Open `events/stream` with a new request ID, `name: "transcript.segment.finalized"` and `arguments: {"meeting_id":"<meeting>"}`. Match notifications by `params._meta["io.modelcontextprotocol/subscriptionId"]`.

1. `notifications/events/active` starts a replay or resume. If `truncated` is true, clear prior text, deduplication state and conclusions derived from it before processing replacements.
2. For each `notifications/events/event`, record `data.segment_id`, `data.text` and the returned timing. Save `cursor` after processing. Delivery is in save order, not speech order. Sort by elapsed time for a readable account, not for resuming.
3. A heartbeat is not speech. On an error indicate the gap. On disconnection reconnect to the same meeting with the last processed `cursor` at the top level, not inside `arguments`. Do not mix it with `maxAgeMs` or a transcript page token.
4. On `notifications/events/terminated` stop and report the reason. To cancel an open stream send `notifications/cancelled` on the same connection with `requestId` equal to the stream request ID. Do not switch meetings or reconnect after cancellation.
