import type { Meter } from "@opentelemetry/api";
import type {
  TelemetryContext,
  TelemetrySpan,
  SpanAttributes,
} from "@earendil-works/pi-telemetry";
import { INFERENCE, pick, valueSafe, type Metadata } from "./privacy.ts";
import type { Times } from "./adapter.ts";

export interface UsageValue {
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
  cost: { total: number };
}

/** Only fields read by the observer. Error text is deliberately absent. */
export interface CodingEvent {
  type: string;
  message?: {
    role: string;
    content?: unknown;
    toolCallId?: string;
    isError?: boolean;
    provider?: string;
    model?: string;
    stopReason?: string;
    usage?: UsageValue;
  };
  toolName?: string;
  toolCallId?: string;
  parentToolCallId?: string;
  args?: unknown;
  result?: unknown;
  isError?: boolean;
  durationMs?: number;
  aborted?: boolean;
  /** Compaction: "manual", "threshold" or "overflow". */
  reason?: string;
}

function modelAttributes(message: NonNullable<CodingEvent["message"]>): Metadata {
  return pick(
    { "gen_ai.request.model": message.model, "gen_ai.provider.name": message.provider },
    ["gen_ai.request.model", "gen_ai.provider.name"],
  );
}

type TelemetryContextWithMetrics = TelemetryContext & {
  readonly metrics: NonNullable<TelemetryContext["metrics"]>;
  readonly propagation: NonNullable<TelemetryContext["propagation"]>;
};

function active(
  parent: TelemetryContext,
  name: string,
  attributes: SpanAttributes = {},
  times: Times = {},
) {
  let span!: TelemetrySpan;
  let finish!: () => void;
  const completed = new Promise<void>((resolve) => {
    finish = resolve;
  });
  void parent
    .startSpan({ name, attributes, ...times }, (value) => {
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

// Characters per text and per attribute, so a batch of spans stays far below the collector's 4 MiB request limit.
const LIMIT = 16_384;
const clip = (text: string) => (text.length > LIMIT ? `${text.slice(0, LIMIT)}…` : text);
const text = (value: unknown) => (typeof value === "string" ? value : clip(JSON.stringify(value) ?? ""));
type Part = Record<string, unknown>;
type Message = { role: string; parts: Part[]; finish_reason?: string };

function shortenedJSON(value: string, limit: number, encode: (prefix: string) => string): string | undefined {
  let low = 0;
  let high = Math.min(value.length, limit);
  let prefix: string | undefined;
  while (low <= high) {
    const length = (low + high) >>> 1;
    const candidate = encode(value.slice(0, length) + "…");
    if (candidate.length <= limit) {
      prefix = candidate;
      low = length + 1;
    } else {
      high = length - 1;
    }
  }
  return prefix;
}

function toolArgumentsJSON(value: unknown): string | undefined {
  const serialized = JSON.stringify(value);
  return serialized && serialized.length > LIMIT
    ? shortenedJSON(serialized, LIMIT, JSON.stringify)
    : serialized;
}

/** Keep complete GenAI parts within the attribute budget, shortening the last text part if needed. */
function messageJSON(messages: Message[]): string {
  const encoded: string[] = [];
  let remaining = LIMIT - 2; // Array brackets.
  for (const { parts, ...message } of messages) {
    const header = JSON.stringify(message).slice(0, -1) + ',"parts":[';
    const overhead = header.length + 2 + (encoded.length ? 1 : 0);
    let available = remaining - overhead;
    const kept: string[] = [];
    for (const part of parts) {
      const comma = kept.length ? 1 : 0;
      const serialized = JSON.stringify(part);
      if (serialized.length + comma <= available) {
        kept.push(serialized);
        available -= serialized.length + comma;
        continue;
      }
      const field = part.type === "text" ? "content" : part.type === "tool_call_response" ? "response" : undefined;
      const value = field && part[field];
      if (field && typeof value === "string") {
        const prefix = shortenedJSON(value, available - comma, (value) => JSON.stringify({ ...part, [field]: value }));
        if (prefix) kept.push(prefix);
      } else if (part.type === "tool_call") {
        const { arguments: _arguments, ...call } = part;
        const metadata = JSON.stringify(call);
        if (metadata.length + comma <= available) kept.push(metadata);
      }
      const last = kept.length ? header + kept.join(",") + "]}" : undefined;
      if (last) encoded.push(last);
      return `[${encoded.join(",")}]`;
    }
    const full = header + kept.join(",") + "]}";
    remaining -= full.length + (encoded.length ? 1 : 0);
    encoded.push(full);
  }
  return `[${encoded.join(",")}]`;
}

/** The content spans carry besides metadata, with Claude Code's switches; everything is off unless turned on. */
export interface Content {
  /** The user's prompts (`OTEL_LOG_USER_PROMPTS`). */
  prompts: boolean;
  /** The agent's answers (`OTEL_LOG_ASSISTANT_RESPONSES`). */
  responses: boolean;
  /** Tool call arguments (`OTEL_LOG_TOOL_DETAILS`). */
  toolArguments: boolean;
  /** Tool call results (`OTEL_LOG_TOOL_CONTENT`). */
  toolResults: boolean;
}
/** A finished model call that Pi's events do not report, such as a guardrail's review of a tool call. */
export interface Inference {
  /** What the call was for, one of INFERENCE; `chat` when left out. */
  operation?: string;
  model?: string;
  provider?: string;
  /** Epoch milliseconds. */
  start: number;
  end: number;
  stopReason?: string;
  usage?: Partial<UsageValue>;
  /** A classifier's answers, exported as JSON: choices and probabilities, never text of the conversation. */
  answers?: unknown;
}
/** The verdict of a check on a tool call, as an OpenTelemetry GenAI evaluation. */
export interface Evaluation {
  name: string;
  label: string;
  /** Model-written text: exported only with the agent's answers (`OTEL_LOG_ASSISTANT_RESPONSES`). */
  explanation?: string;
}
export const NO_CONTENT: Content = { prompts: false, responses: false, toolArguments: false, toolResults: false };
export type UserTextFilter = (value: string, content: Readonly<Content>) => string;
// Text that is not turned on keeps its place in the conversation but not its words, as in Claude Code.
const REDACTED = "<REDACTED>";
/** Pi content as OpenTelemetry GenAI message parts. Thinking and image data are left out. */
function parts(value: unknown, showText: boolean, toolArguments: boolean, filter = (value: string) => value): Part[] {
  const textPart = (value: unknown): Part[] =>
    value ? [{ type: "text", content: showText ? clip(filter(String(value))) : REDACTED }] : [];
  if (typeof value === "string") return textPart(value);
  if (!Array.isArray(value)) return [];
  return value.flatMap((block): Part[] => {
    if (block?.type === "text") return textPart(block.text);
    if (block?.type === "image") return [{ type: "blob", modality: "image", mime_type: block.mimeType }];
    if (block?.type === "toolCall")
      return [{ type: "tool_call", id: block.id, name: block.name, ...(toolArguments ? { arguments: block.arguments } : {}) }];
    return [];
  });
}
/** A tool result's text; images are named, not included. */
const resultText = (result: unknown) => {
  const value = (result as { content?: unknown } | undefined)?.content;
  return Array.isArray(value)
    ? parts(value, true, false)
        .map((part) => part.content ?? `[${String(part.modality)}]`)
        .join("\n")
    : text(result);
};
/** A Pi message as an OpenTelemetry GenAI message, or nothing when it has nothing to show. */
function genAIMessage(message: NonNullable<CodingEvent["message"]>, content: Content, filter?: UserTextFilter): Message | undefined {
  if (message.role === "toolResult")
    return content.toolResults && !message.isError
      ? { role: "tool", parts: [{ type: "tool_call_response", id: message.toolCallId, response: clip(resultText(message)) }] }
      : undefined;
  const assistant = message.role === "assistant";
  if (!assistant && message.role !== "user") return undefined;
  const allowed = parts(message.content, assistant ? content.responses : content.prompts, content.toolArguments,
    !assistant && filter ? (value) => filter(value, content) : undefined);
  if (!allowed.length) return undefined;
  return {
    role: assistant ? "assistant" : "user",
    parts: allowed,
    ...(assistant ? { finish_reason: message.stopReason } : {}),
  };
}

export function codingObserver(
  telemetry: TelemetryContextWithMetrics,
  meter: Meter,
  /** The parent of the next run, read when it starts: W3C `traceparent`, or nothing for a new trace. */
  parent: () => string | undefined = () => undefined,
  content: Content = NO_CONTENT,
  /** `agent.harness.*` attributes of every run. */
  harness: Metadata = {},
  filter?: UserTextFilter,
) {
  // Messages that ended since the run settled, and since the last model call, in GenAI form.
  let runInput: Message[] = [];
  let runOutput: Message | undefined;
  let modelInput: Message[] = [];
  let run: ReturnType<typeof active> | undefined;
  let runStarted: number | undefined;
  let inferenceParent: TelemetryContext | undefined;
  let inference: ReturnType<typeof active> | undefined;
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
    result.observe(runStarted === undefined ? 0 : 1);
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
  const stopOf = (reason = "") =>
    ["stop", "length", "toolUse", "error", "aborted", "deferred", "pending"].includes(reason) ? reason : "unknown";
  /** Counts a model call's tokens and cost, and gives its token attributes. */
  const usageOf = (usage: Partial<UsageValue> | undefined, labels: Metadata): SpanAttributes => {
    const attributes: SpanAttributes = {};
    if (!usage) return attributes;
    for (const [kind, key, attribute] of [
      ["input", "input", "gen_ai.usage.input_tokens"],
      ["output", "output", "gen_ai.usage.output_tokens"],
      ["cache_read", "cacheRead", "gen_ai.usage.cache_read.input_tokens"],
      ["cache_write", "cacheWrite", "gen_ai.usage.cache_write.input_tokens"],
    ] as const) {
      const value = usage[key];
      if (typeof value === "number" && Number.isFinite(value) && value >= 0) {
        tokens.add(value, { ...labels, kind });
        if (kind !== "input") attributes[attribute] = value;
      }
    }
    const inputs = [usage.input, usage.cacheRead, usage.cacheWrite]
      .filter((value): value is number => typeof value === "number" && Number.isFinite(value) && value >= 0);
    // A classifier may report no tokens at all; Pi's own messages always carry the three.
    if (inputs.length) attributes["gen_ai.usage.input_tokens"] = inputs.reduce((total, value) => total + value, 0);
    // Events come from the Pi runtime, not from the type: a provider may omit cost.
    const total = usage.cost?.total;
    if (typeof total === "number" && Number.isFinite(total) && total >= 0) cost.add(total, labels);
    return attributes;
  };
  const settle = (aborted: boolean) => {
    for (const tool of tools.values()) tool.end({ outcome: "aborted" });
    tools.clear();
    model?.end({ "gen_ai.response.finish_reasons": ["aborted"] });
    model = undefined;
    endCompaction("aborted");
    const outcome = aborted ? "aborted" : finalOutcome;
    if (runStarted !== undefined) {
      runDuration.record(performance.now() - runStarted, { outcome });
      runStarted = undefined;
    }
    const root = run ?? inference;
    if (root) {
      if (outcome === "error") root.span.setStatus({ status: "error", error: { name: "provider_error", message: "" } });
      if (inference && aborted) inference.span.setAttributes({ "gen_ai.response.finish_reasons": ["aborted"] });
      root.end({
        outcome,
        aborted: outcome === "aborted",
        ...(runInput.length ? { "gen_ai.input.messages": messageJSON(runInput) } : {}),
        ...(runOutput ? { "gen_ai.output.messages": messageJSON([runOutput]) } : {}),
      });
    }
    run = undefined;
    inference = undefined;
    finalOutcome = "done";
    runInput = [];
    runOutput = undefined;
    modelInput = [];
    inferenceParent = undefined;
  };
  return {
    /**
     * `session` gives Pi's session ID, which MLflow groups traces by. `agent` selects the root kind at the first
     * agent_start: invoke_agent with active tools, otherwise a logical chat root. Retries retain that choice.
     */
    handle(
      event: CodingEvent,
      session: () => string | undefined = () => undefined,
      agent: () => boolean = () => true,
    ): void {
      try {
        // A run spans every low-level agent run until `agent_settled`: retries, compaction retries and queued messages.
        if (event.type === "agent_start") {
          if (runStarted !== undefined) return;
          runStarted = performance.now();
          if (!agent()) {
            inferenceParent = extract(parent());
            return;
          }
          run ??= active(
            extract(parent()) ?? telemetry,
            // OpenTelemetry GenAI span names, the same for any agent harness.
            "invoke_agent",
            {
              ...harness,
              "gen_ai.operation.name": "invoke_agent",
              ...pick({ "session.id": session() }, ["session.id"]),
            },
          );
          return;
        }
        // The prompt, steers, queued messages and tool results; the model call that follows reads them.
        if (event.type === "message_end" && event.message && event.message.role !== "assistant") {
          const message = genAIMessage(event.message, content, filter);
          if (!message) return;
          if (event.message.role !== "toolResult") runInput.push(message);
          modelInput.push(message);
          return;
        }
        if (event.type === "agent_settled") {
          settle(event.aborted === true);
          return;
        }
        if (event.type === "session_before_compact") {
          endCompaction("aborted");
          compaction = active(
            run?.span ?? inference?.span ?? telemetry,
            "compaction",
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
          model?.end({ "gen_ai.response.finish_reasons": ["aborted"] });
          first = false;
          const pending = new Set(modelInput);
          // Pending user messages already have their position among tool results; prepend only earlier prompts.
          const input = run ? modelInput : [...runInput.filter((message) => !pending.has(message)), ...modelInput];
          modelInput = [];
          const name = valueSafe(event.message.model) ? `chat ${event.message.model}` : "chat";
          const attributes = { "gen_ai.operation.name": "chat", ...modelAttributes(event.message) };
          // The logical inference outlives each attempt so its root reports the final answer and outcome.
          if (!run) inference ??= active(inferenceParent ?? telemetry, name, { ...harness, ...attributes });
          model = active(run?.span ?? inference!.span, name, attributes);
          if (!run) model.span.setAttributes(harness);
          if (input.length) model.span.setAttributes({ "gen_ai.input.messages": messageJSON(input) });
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
          const stop = stopOf(message.stopReason);
          finalOutcome = stop === "error" ? "error" : stop === "aborted" ? "aborted" : "done";
          const output = genAIMessage(message, content);
          if (!run || output?.parts.some((part) => part.type === "text")) runOutput = output;
          inference?.span.setAttributes({ ...modelAttributes(message), "gen_ai.response.finish_reasons": [stop] });
          const usageAttributes: SpanAttributes = {
            ...(output ? { "gen_ai.output.messages": messageJSON([output]) } : {}),
            ...usageOf(message.usage, labels),
          };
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
            model.end({ ...modelAttributes(message), ...usageAttributes, "gen_ai.response.finish_reasons": [stop] });
            model = undefined;
          }
          return;
        }
        if (event.type === "tool_execution_start" && event.toolCallId) {
          const parent = event.parentToolCallId
            ? tools.get(event.parentToolCallId)?.span
            : undefined;
          tools.get(event.toolCallId)?.end({ outcome: "aborted" });
          const tool = active(
            parent ?? run?.span ?? inference?.span ?? telemetry,
            valueSafe(event.toolName) ? `execute_tool ${event.toolName}` : "execute_tool",
            pick(
              {
                "gen_ai.operation.name": "execute_tool",
                "gen_ai.tool.name": event.toolName,
                "gen_ai.tool.call.id": event.toolCallId,
              },
              [
                "gen_ai.operation.name",
                "gen_ai.tool.name",
                "gen_ai.tool.call.id",
              ],
            ),
          );
          if (content.toolArguments && event.args !== undefined) tool.span.setAttributes({ "gen_ai.tool.call.arguments": toolArgumentsJSON(event.args) });
          tools.set(event.toolCallId, tool);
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
            ...(content.toolResults && !event.isError && event.result !== undefined ? { "gen_ai.tool.call.result": clip(resultText(event.result)) } : {}),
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
    /** Reports a model call made while a tool call ran as a span under that call, named for its operation. */
    inference(toolCallId: string, call: Inference): void {
      try {
        const tool = tools.get(toolCallId);
        if (!tool) return;
        const stop = stopOf(call.stopReason);
        const labels = pick({ provider: call.provider, model: call.model }, ["provider", "model"]);
        const operation = INFERENCE.includes(call.operation ?? "") ? call.operation! : "chat";
        const attributes = { "gen_ai.operation.name": operation, ...modelAttributes({ role: "assistant", ...call }) };
        const span = active(tool.span, valueSafe(call.model) ? `${operation} ${call.model}` : operation, attributes,
          { startTime: call.start, endTime: call.end });
        modelDuration.record(call.end - call.start, { ...labels, stop });
        if (stop === "error") span.span.setStatus({ status: "error", error: { name: "provider_error", message: "" } });
        span.end({
          ...usageOf(call.usage, labels),
          "gen_ai.response.finish_reasons": [stop],
          ...(call.answers === undefined ? {} : { "pi.classification.answers": text(call.answers) }),
        });
      } catch {
        /* As in handle. */
      }
    },
    /** Records a check's verdict on the span of the running tool call it judged. */
    evaluation(toolCallId: string, result: Evaluation): void {
      try {
        tools.get(toolCallId)?.span.setAttributes({
          ...pick({ "gen_ai.evaluation.name": result.name, "gen_ai.evaluation.score.label": result.label },
            ["gen_ai.evaluation.name", "gen_ai.evaluation.score.label"]),
          ...(content.responses && result.explanation ? { "gen_ai.evaluation.explanation": clip(result.explanation) } : {}),
        });
      } catch {
        /* As in handle. */
      }
    },
    /** Links the running run to work elsewhere that sent it more input, such as a steer from another agent. */
    link(traceparent: string): void {
      const context = extract(traceparent);
      if (context && context !== telemetry) (run ?? inference)?.span.addLink({ context });
    },
    close() {
      settle(true);
      live.removeCallback(callback);
    },
  };
}
