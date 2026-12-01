import type { Attributes } from "@opentelemetry/api";
import type { SpanAttributes } from "@earendil-works/pi-telemetry";
import type { ReadableSpan } from "@opentelemetry/sdk-trace";

// OpenTelemetry GenAI semantic conventions, which MLflow reads for span types, models and token counts.
const genAI = [
  "gen_ai.operation.name",
  "gen_ai.request.model",
  "gen_ai.provider.name",
  "gen_ai.tool.name",
  "gen_ai.tool.call.id",
  "gen_ai.usage.input_tokens",
  "gen_ai.usage.output_tokens",
  "gen_ai.usage.cache_read.input_tokens",
  "gen_ai.usage.cache_write.input_tokens",
  "gen_ai.evaluation.name",
  "gen_ai.evaluation.score.label",
];
/** Prompts, answers, tool arguments and results as JSON text, an evaluation's explanation, and a classifier's answers. Spans carry them; logs and metrics never do. */
export const CONTENT = [
  "gen_ai.input.messages",
  "gen_ai.output.messages",
  "gen_ai.tool.call.arguments",
  "gen_ai.tool.call.result",
  "gen_ai.evaluation.explanation",
  "pi.classification.answers",
];
const coding = [
  "outcome",
  "duration_ms",
  "executed",
  "aborted",
  "session.id",
  "agent.harness.name",
  "agent.harness.source",
  ...genAI,
];
/** Model calls: `chat` is Pi's own; an extension that checks a tool call reports its classifier's and its reviewer's. */
export const INFERENCE = ["chat", "classify", "review"];
/** Allowlists by span kind: the GenAI operation, which also begins the span name, or the name of the others. */
export const SPANS: Record<string, readonly string[]> = {
  invoke_agent: coding,
  ...Object.fromEntries(INFERENCE.map((operation) => [operation, coding])),
  execute_tool: coding,
  compaction: ["reason", "outcome"],
};
export function spanKind(name: string, attributes: Record<string, unknown>): string {
  const operation = attributes["gen_ai.operation.name"];
  return typeof operation === "string" && SPANS[operation] ? operation : name;
}
const EVENTS: Record<string, readonly string[]> = {
  "pi.coding.first_event": [],
};
const METRICS: Record<string, readonly string[]> = {
  "pi.ai.tokens": ["provider", "model", "kind"],
  "pi.ai.cost": ["provider", "model"],
  "pi.otel.tool.attempts": ["tool", "phase", "outcome"],
  "pi.otel.tool.duration": ["tool", "phase", "outcome"],
  "pi.otel.export.errors": ["signal"],
  "pi.coding.model.duration": ["provider", "model", "stop"],
  "pi.coding.tool.results": ["tool", "outcome", "executed"],
  "pi.coding.run.duration": ["outcome"],
  "pi.coding.compaction": ["reason", "outcome"],
};
export function valueSafe(value: unknown): value is string | number | boolean {
  return (
    typeof value === "boolean" ||
    (typeof value === "number" && Number.isFinite(value)) ||
    (typeof value === "string" &&
      value.length <= 128 &&
      /^[\w.:/@+\-=]+$/.test(value) &&
      !/^(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|tskey-|eyJ)/.test(value))
  );
}
export type Metadata = Record<string, string | number | boolean>;
export function pick(
  attributes: Record<string, unknown> = {},
  allowed: readonly string[],
): Metadata {
  return Object.fromEntries<string | number | boolean>(
    allowed.flatMap((key) => {
      const value = attributes[key];
      return valueSafe(value) ? [[key, value]] : [];
    }),
  );
}
export function metricAttributes(
  name: string,
  attributes: SpanAttributes,
): SpanAttributes | undefined {
  return METRICS[name] ? pick(attributes, METRICS[name]) : undefined;
}
export function eventAttributes(
  name: string,
  attributes: Record<string, unknown>,
): Attributes | undefined {
  return EVENTS[name] ? pick(attributes, EVENTS[name]) : undefined;
}
export function errorCategory(name?: string): string {
  const category = name ?? "";
  return ["provider_error", "tool_error", "compaction_error"].includes(category)
    ? category
    : "operation_error";
}
export function safeSpan(span: ReadableSpan): ReadableSpan {
  const allowed = SPANS[spanKind(span.name, span.attributes)];
  const category =
    typeof span.attributes["error.type"] === "string"
      ? errorCategory(span.attributes["error.type"])
      : undefined;
  return {
    ...span,
    name: allowed ? span.name : "operation",
    spanContext: () => span.spanContext(),
    resource: span.resource,
    instrumentationScope: span.instrumentationScope,
    startTime: span.startTime,
    endTime: span.endTime,
    duration: span.duration,
    kind: span.kind,
    attributes: {
      ...pick(span.attributes, allowed ?? []),
      ...(allowed
        ? Object.fromEntries(CONTENT.flatMap((key) => (typeof span.attributes[key] === "string" ? [[key, span.attributes[key]]] : [])))
        : {}),
      ...(INFERENCE.includes(spanKind(span.name, span.attributes)) && Array.isArray(span.attributes["gen_ai.response.finish_reasons"])
        ? { "gen_ai.response.finish_reasons": span.attributes["gen_ai.response.finish_reasons"]
            .slice(0, 16).filter((value) => typeof value === "string" && valueSafe(value)) }
        : {}),
      ...(category ? { "error.type": category } : {}),
    },
    status: { code: span.status.code }, // Never export the description, exception message or stack.
    events: span.events.flatMap((event) => {
      const attributes = eventAttributes(event.name, event.attributes ?? {});
      return attributes ? [{ ...event, attributes }] : [];
    }),
    links: span.links.map((link) => ({ ...link, attributes: {} })),
  };
}
