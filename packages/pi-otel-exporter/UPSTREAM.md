# Upstream

Derived from [`@leocavalcante/pi-otel`](https://github.com/leocavalcante/pi-otel) 0.1.7 (MIT, see `LICENSE`), npm tarball read on 2026-11-29.

| File | Change |
| --- | --- |
| `src/adapter.ts` | Unchanged. |
| `src/privacy.ts` | Keeps the coding-agent allowlists only (no Pi Durable), adds the `pi.coding.compaction` span and metric and the OpenTelemetry GenAI attributes. |
| `src/coding.ts` | Adds compaction spans, GenAI attributes, the run's parent from `TRACEPARENT`, and `traceparent(toolCallId)` / `link(traceparent)` for other extensions. |
| `src/otel.ts` | Replaces `src/index.ts`: OTLP/HTTP protobuf exporters instead of JSON, every safe `OTEL_RESOURCE_ATTRIBUTES` pair, no Durable or ModelRuntime support. |
| `src/extension.ts` | Also observes compaction and publishes the extension API on `globalThis[Symbol.for("pi-otel-exporter")]`. |
