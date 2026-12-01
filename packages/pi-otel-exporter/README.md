# pi-otel-exporter

A Pi package that exports OpenTelemetry traces, metrics and logs of Pi runs over OTLP/HTTP protobuf. Content is off
unless turned on with Claude Code's variables: `OTEL_LOG_USER_PROMPTS` and `OTEL_LOG_ASSISTANT_RESPONSES` (otherwise
`<REDACTED>`; responses follow prompts unless set), `OTEL_LOG_TOOL_DETAILS` (tool arguments) and `OTEL_LOG_TOOL_CONTENT`
(tool results). Content goes in the OpenTelemetry GenAI attributes `gen_ai.input.messages`, `gen_ai.output.messages`,
`gen_ai.tool.call.arguments` and `gen_ai.tool.call.result`, clipped at 16,384 characters, and never in logs or
metrics. GenAI message attributes remain valid JSON when shortened. Error text is never exported. Derived from `@leocavalcante/pi-otel` (`UPSTREAM.md`).

It reads only the standard variables, so it runs the same inside and outside Dahlia:
`OTEL_EXPORTER_OTLP_ENDPOINT` (or `OTEL_EXPORTER_OTLP_{TRACES,METRICS,LOGS}_ENDPOINT`), `OTEL_EXPORTER_OTLP_HEADERS`,
`OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES`, `OTEL_METRIC_EXPORT_INTERVAL`, `OTEL_SDK_DISABLED`, the `OTEL_LOG_*`
switches above, and `TRACEPARENT` for the parent of the next run. Without an endpoint it does nothing.

Span names are the OpenTelemetry GenAI ones, the same for any agent harness. Each run carries Pi's session ID
(`session.id`), `agent.harness.name` (`pi`) and any `agent.harness.*` pair of `OTEL_RESOURCE_ATTRIBUTES`.
Model spans are `CLIENT` spans and record the model and provider as `gen_ai.request.model` and `gen_ai.provider.name`.
`gen_ai.usage.input_tokens` includes uncached input, cache reads and cache writes; the token metrics retain those
separate categories. Finish reasons use `gen_ai.response.finish_reasons` (a string array), and tool identity uses only
`gen_ai.tool.name` / `gen_ai.tool.call.id`. A single inference has a `chat <model>` root that stays open until the turn
settles and carries the filtered input, final answer and final outcome. Each attempt is its child; failed attempts
retain their errors. Only attempt spans carry token usage, so the root does not duplicate token counts.
The first `agent_start` selects the turn's root kind. Retries retain it even if extensions add or remove active tools;
tool spans, filtered results and incoming links stay on that root. Pending user messages and tool results keep Pi's
event order before clipping; earlier prompts are prepended without duplicating pending users. The next turn selects its own kind.
An external `TRACEPARENT` parents the inference root. Settling the turn clears that context.

| Span | From | To |
| --- | --- | --- |
| `invoke_agent` | the first `agent_start` | `agent_settled`; none when the first start has no active tools, a single inference |
| `chat <model>` (attempt) | assistant `message_start` | its `message_end` |
| `chat <model>` (single-inference root) | the first assistant `message_start` | `agent_settled`; under any supplied `TRACEPARENT`, with each attempt as a child |
| `execute_tool <tool>` | `tool_execution_start` | `tool_execution_end` |
| `compaction` | `session_before_compact` | `session_compact` or `session_compact_failed` |
| `classify <model>`, `review <model>` | the `start` of an `inference` call | its `end`; under the `execute_tool` span of its tool call |

Another extension in the same Pi process can hand the trace to work it starts elsewhere:
`globalThis[Symbol.for("pi-otel-exporter")]?.traceparent(toolCallId)` and `.link(traceparent)`.

An extension that checks a tool call before it runs, such as a guardrail, reports what Pi's events do not show while
the call's span is open: `.inference(toolCallId, { operation, model, provider, start, end, stopReason, usage, answers })` for each model
call it made (`operation` is `classify` for a classifier and `review` for a reviewing model, which OpenTelemetry GenAI
does not name; epoch milliseconds; tokens and cost count in the metrics; a classifier's `answers`, choices and
probabilities without text validated by the calling extension, become the JSON attribute `pi.classification.answers` whatever the content switches say), and
`.evaluation(toolCallId, { name, label, explanation })` for its verdict, which the `execute_tool` span carries as
`gen_ai.evaluation.name`, `gen_ai.evaluation.score.label` and, with `OTEL_LOG_ASSISTANT_RESPONSES`,
`gen_ai.evaluation.explanation`.

```sh
pnpm install        # this package is its own pnpm workspace
pnpm build          # writes apps/macos/Sources/Dahlia/PiExtension/pi-otel-exporter
pnpm check          # verifies that output is current and runs the tests (one loads the bundle in the `pi` on PATH)
```
