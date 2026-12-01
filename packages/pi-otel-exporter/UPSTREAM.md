# Upstream

Derived from [`@leocavalcante/pi-otel`](https://github.com/leocavalcante/pi-otel) 0.1.7 (MIT, see `LICENSE`), npm tarball read on 2026-11-29.

| File | Change |
| --- | --- |
| `src/adapter.ts` | Uses CLIENT kind for GenAI chat spans; other spans remain INTERNAL. A span can be given its start and end time. |
| `src/privacy.ts` | Keeps the coding-agent allowlists only (no Pi Durable), keyed by span kind; adds the compaction span and metric, the OpenTelemetry GenAI attributes, and the content attributes, which spans carry and logs never do. |
| `src/coding.ts` | Uses the OpenTelemetry GenAI span names; adds compaction spans, GenAI attributes, the conversation content behind Claude Code's `OTEL_LOG_*` switches, `session.id` and `agent.harness.*`, the run's parent from `TRACEPARENT`, and `traceparent(toolCallId)` / `link(traceparent)` / `inference(toolCallId, call)` / `evaluation(toolCallId, result)` for other extensions. |
| `src/otel.ts` | Replaces `src/index.ts`: OTLP/HTTP protobuf exporters instead of JSON, every safe `OTEL_RESOURCE_ATTRIBUTES` pair, the `OTEL_LOG_*` switches, a lifecycle log instead of a lifecycle span, no Durable or ModelRuntime support. |
| `src/extension.ts` | Also observes compaction and publishes the extension API on `globalThis[Symbol.for("pi-otel-exporter")]`. |
