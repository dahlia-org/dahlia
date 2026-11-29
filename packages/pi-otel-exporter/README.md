# pi-otel-exporter

A Pi package that exports metadata-only OpenTelemetry traces, metrics and logs of Pi runs over OTLP/HTTP protobuf. It
never exports prompts, answers, tool arguments or results, or error text. Derived from `@leocavalcante/pi-otel`
(`UPSTREAM.md`).

It reads only the standard variables, so it runs the same inside and outside Dahlia:
`OTEL_EXPORTER_OTLP_ENDPOINT` (or `OTEL_EXPORTER_OTLP_{TRACES,METRICS,LOGS}_ENDPOINT`), `OTEL_EXPORTER_OTLP_HEADERS`,
`OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES`, `OTEL_METRIC_EXPORT_INTERVAL`, `OTEL_SDK_DISABLED`, and `TRACEPARENT`
for the parent of the next run. Without an endpoint it does nothing.

| Span | From | To |
| --- | --- | --- |
| `pi.coding.run` | the first `agent_start` | `agent_settled` |
| `pi.coding.model` | assistant `message_start` | its `message_end` |
| `pi.coding.tool` | `tool_execution_start` | `tool_execution_end` |
| `pi.coding.compaction` | `session_before_compact` | `session_compact` or `session_compact_failed` |

Another extension in the same Pi process can hand the trace to work it starts elsewhere:
`globalThis[Symbol.for("pi-otel-exporter")]?.traceparent(toolCallId)` and `.link(traceparent)`.

```sh
pnpm install        # this package is its own pnpm workspace
pnpm build          # writes apps/macos/Sources/Dahlia/PiExtension/pi-otel-exporter
pnpm check          # verifies that output is current and runs the tests (one loads the bundle in the `pi` on PATH)
```
