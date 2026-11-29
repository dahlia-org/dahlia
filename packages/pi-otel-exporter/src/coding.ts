import type { Meter } from "@opentelemetry/api";
import type {
  TelemetryContext,
  TelemetrySpan,
  SpanAttributes,
} from "@earendil-works/pi-telemetry";
import { pick } from "./privacy.ts";

export interface UsageValue {
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
  cost: { total: number };
}

/** Only fields read by the observer. Message content, args, results and errors are deliberately absent. */
export interface CodingEvent {
  type: string;
  message?: {
    role: string;
    provider?: string;
    model?: string;
    stopReason?: string;
    usage?: UsageValue;
  };
  toolName?: string;
  toolCallId?: string;
  parentToolCallId?: string;
  isError?: boolean;
  durationMs?: number;
  aborted?: boolean;
  /** Compaction: "manual", "threshold" or "overflow". */
  reason?: string;
}
type TelemetryContextWithMetrics = TelemetryContext & {
  readonly metrics: NonNullable<TelemetryContext["metrics"]>;
  readonly propagation: NonNullable<TelemetryContext["propagation"]>;
};

function active(
  parent: TelemetryContext,
  name: string,
  attributes: SpanAttributes = {},
) {
  let span!: TelemetrySpan;
  let finish!: () => void;
  const completed = new Promise<void>((resolve) => {
    finish = resolve;
  });
  void parent
    .startSpan({ name, attributes }, (value) => {
      span = value;
      return completed;
    })
    .catch(() => undefined);
  let ended = false;
  return {
    span,
    started: performance.now(),
    end(attributes: SpanAttributes = {}) {
      if (ended) return;
      ended = true;
      span.setAttributes(attributes);
      finish();
    },
  };
}

const W3C = /^[\da-f]{2}-[\da-f]{32}-[\da-f]{16}-[\da-f]{2}$/;

export function codingObserver(
  telemetry: TelemetryContextWithMetrics,
  meter: Meter,
  /** The parent of the next run, read when it starts: W3C `traceparent`, or nothing for a new trace. */
  parent: () => string | undefined = () => undefined,
) {
  let run: ReturnType<typeof active> | undefined;
  let model: ReturnType<typeof active> | undefined;
  let compaction: ReturnType<typeof active> | undefined;
  let first = false;
  let finalOutcome = "done";
  const tools = new Map<string, ReturnType<typeof active>>();
  const tokens = telemetry.metrics.counter("pi.ai.tokens", { unit: "token" });
  const cost = telemetry.metrics.counter("pi.ai.cost", { unit: "USD" });
  const modelDuration = telemetry.metrics.histogram(
    "pi.coding.model.duration",
    { unit: "ms" },
  );
  const attempts = telemetry.metrics.counter("pi.otel.tool.attempts");
  const toolDuration = telemetry.metrics.histogram("pi.otel.tool.duration", {
    unit: "ms",
  });
  const outcomes = telemetry.metrics.counter("pi.coding.tool.results");
  const runDuration = telemetry.metrics.histogram("pi.coding.run.duration", {
    unit: "ms",
  });
  const compactions = telemetry.metrics.counter("pi.coding.compaction");
  const live = meter.createObservableGauge("pi.coding.active");
  const callback = (result: { observe(value: number): void }) => {
    result.observe(run ? 1 : 0);
  };
  live.addCallback(callback);
  const extract = (traceparent: string | undefined) =>
    traceparent && W3C.test(traceparent)
      ? telemetry.propagation.extract({ traceparent })
      : undefined;
  const endCompaction = (outcome: string) => {
    if (!compaction) return;
    if (outcome !== "done")
      compaction.span.setStatus({
        status: "error",
        error: { name: "compaction_error", message: "" },
      });
    compaction.end({ outcome });
    compaction = undefined;
  };
  const settle = (aborted: boolean) => {
    for (const tool of tools.values()) tool.end({ outcome: "aborted" });
    tools.clear();
    model?.end({ stop: "aborted" });
    model = undefined;
    endCompaction("aborted");
    if (run) {
      const outcome = aborted ? "aborted" : finalOutcome;
      if (outcome === "error") run.span.setStatus({ status: "error", error: { name: "provider_error", message: "" } });
      runDuration.record(performance.now() - run.started, { outcome });
      run.end({ outcome, aborted: outcome === "aborted" });
      run = undefined;
      finalOutcome = "done";
    }
  };
  return {
    handle(event: CodingEvent): void {
      try {
        // A run spans every low-level agent run until `agent_settled`: retries, compaction retries and queued messages.
        if (event.type === "agent_start") {
          run ??= active(
            extract(parent()) ?? telemetry,
            "pi.coding.run",
            { "gen_ai.operation.name": "invoke_agent" },
          );
          return;
        }
        if (event.type === "agent_settled") {
          settle(event.aborted === true);
          return;
        }
        if (event.type === "session_before_compact") {
          endCompaction("aborted");
          compaction = active(
            run?.span ?? telemetry,
            "pi.coding.compaction",
            pick({ reason: event.reason }, ["reason"]),
          );
          return;
        }
        if (
          event.type === "session_compact" ||
          event.type === "session_compact_failed"
        ) {
          const outcome =
            event.type === "session_compact"
              ? "done"
              : event.aborted
                ? "aborted"
                : "error";
          compactions.add(1, { reason: event.reason, outcome });
          endCompaction(outcome);
          return;
        }
        if (
          event.type === "message_start" &&
          event.message?.role === "assistant"
        ) {
          model?.end({ stop: "aborted" });
          first = false;
          model = active(
            run?.span ?? telemetry,
            "pi.coding.model",
            pick(
              {
                provider: event.message.provider,
                model: event.message.model,
                "gen_ai.operation.name": "chat",
                "gen_ai.provider.name": event.message.provider,
                "gen_ai.request.model": event.message.model,
              },
              [
                "provider",
                "model",
                "gen_ai.operation.name",
                "gen_ai.provider.name",
                "gen_ai.request.model",
              ],
            ),
          );
          return;
        }
        if (event.type === "message_update" && model && !first) {
          first = true;
          model.span.addEvent("pi.coding.first_event");
          return;
        }
        if (
          event.type === "message_end" &&
          event.message?.role === "assistant"
        ) {
          const message = event.message;
          const labels = pick(
            { provider: message.provider, model: message.model },
            ["provider", "model"],
          );
          const stopReason = message.stopReason ?? "";
          const stop = [
            "stop",
            "length",
            "toolUse",
            "error",
            "aborted",
            "deferred",
            "pending",
          ].includes(stopReason)
            ? stopReason
            : "unknown";
          finalOutcome = stop === "error" ? "error" : stop === "aborted" ? "aborted" : "done";
          const usage = message.usage;
          const usageAttributes: SpanAttributes = {};
          if (usage) {
            for (const [kind, key, attribute] of [
              ["input", "input", "gen_ai.usage.input_tokens"],
              ["output", "output", "gen_ai.usage.output_tokens"],
              ["cache_read", "cacheRead", "gen_ai.usage.cache_read.input_tokens"],
              ["cache_write", "cacheWrite", "gen_ai.usage.cache_write.input_tokens"],
            ] as const) {
              if (Number.isFinite(usage[key]) && usage[key] >= 0) {
                tokens.add(usage[key], { ...labels, kind });
                usageAttributes[attribute] = usage[key];
              }
            }
            // Events come from the Pi runtime, not from the type: a provider may omit cost.
            if (Number.isFinite(usage.cost?.total) && usage.cost.total >= 0)
              cost.add(usage.cost.total, labels);
          }
          if (model) {
            modelDuration.record(performance.now() - model.started, {
              ...labels,
              stop,
            });
            if (stop === "error")
              model.span.setStatus({
                status: "error",
                error: { name: "provider_error", message: "" },
              });
            model.end({ ...labels, ...usageAttributes, stop });
            model = undefined;
          }
          return;
        }
        if (event.type === "tool_execution_start" && event.toolCallId) {
          const parent = event.parentToolCallId
            ? tools.get(event.parentToolCallId)?.span
            : undefined;
          tools.get(event.toolCallId)?.end({ outcome: "aborted" });
          tools.set(
            event.toolCallId,
            active(
              parent ?? run?.span ?? telemetry,
              "pi.coding.tool",
              pick(
                {
                  "tool.name": event.toolName,
                  "tool.call_id": event.toolCallId,
                  "gen_ai.operation.name": "execute_tool",
                  "gen_ai.tool.name": event.toolName,
                  "gen_ai.tool.call.id": event.toolCallId,
                },
                [
                  "tool.name",
                  "tool.call_id",
                  "gen_ai.operation.name",
                  "gen_ai.tool.name",
                  "gen_ai.tool.call.id",
                ],
              ),
            ),
          );
          return;
        }
        if (event.type === "tool_execution_end" && event.toolCallId) {
          const current = tools.get(event.toolCallId);
          const outcome = event.isError ? "error" : "done";
          const duration = event.durationMs;
          const executed =
            typeof duration === "number" && Number.isFinite(duration);
          const labels = pick(
            { tool: event.toolName, phase: "execute", outcome },
            ["tool", "phase", "outcome"],
          );
          attempts.add(1, labels);
          outcomes.add(1, {
            tool: labels.tool,
            outcome,
            executed,
          });
          if (executed) toolDuration.record(duration, labels);
          if (event.isError)
            current?.span.setStatus({
              status: "error",
              error: { name: "tool_error", message: "" },
            });
          current?.end({
            outcome,
            executed,
            duration_ms: duration,
          });
          tools.delete(event.toolCallId);
        }
      } catch {
        /* Observation never changes model, tools, prompts or hook decisions. */
      }
    },
    /** The W3C `traceparent` of a running tool call, for work it starts in another process. */
    traceparent(toolCallId: string): string | undefined {
      const span = tools.get(toolCallId)?.span;
      return span ? telemetry.propagation.inject(span)?.traceparent : undefined;
    },
    /** Links the running run to work elsewhere that sent it more input, such as a steer from another agent. */
    link(traceparent: string): void {
      const context = extract(traceparent);
      if (context && context !== telemetry) run?.span.addLink({ context });
    },
    close() {
      settle(true);
      live.removeCallback(callback);
    },
  };
}
