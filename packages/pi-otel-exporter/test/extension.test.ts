import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { createServer } from "node:http";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { SpanKind, SpanStatusCode } from "@opentelemetry/api";
import { InMemorySpanExporter } from "@opentelemetry/sdk-trace";
import { InMemoryLogRecordExporter } from "@opentelemetry/sdk-logs";
import { AggregationTemporality, InMemoryMetricExporter } from "@opentelemetry/sdk-metrics";
import { contentFromEnvironment, createPiOtel } from "../src/otel.ts";
import { NO_CONTENT } from "../src/coding.ts";
import extension, { API, type ExporterAPI } from "../src/extension.ts";

const SECRET = "PRIVATE-MARKER-prompt-text";
// Spans end a few microtasks after their callback settles.
const settle = () => new Promise((resolve) => setImmediate(resolve));

const everything = { prompts: true, responses: true, toolArguments: true, toolResults: true };

function harness(content = everything) {
  const traces = new InMemorySpanExporter();
  const logs = new InMemoryLogRecordExporter();
  const metrics = new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE);
  const otel = createPiOtel({ traces, logs, metrics });
  let parent: string | undefined;
  const observer = otel.codingObserver(() => parent, content);
  return {
    otel,
    observer,
    setParent: (value: string | undefined) => { parent = value; },
    spans: async () => {
      await settle();
      await otel.forceFlush();
      return traces.getFinishedSpans();
    },
    logs,
    metrics,
  };
}

const assistant = (type: string, extra: object = {}) => ({
  type,
  message: { role: "assistant", provider: "anthropic", model: "claude-test", content: SECRET, ...extra },
});

test("a run nests model and tool spans, with GenAI attributes and the conversation", async () => {
  const { observer, spans, otel, logs } = harness();
  observer.handle({ type: "agent_start" }, () => "session-1");
  observer.handle({ type: "message_end", message: { role: "user", content: "" } });
  observer.handle({ type: "message_end", message: { role: "user", content: [{ type: "text", text: "list files" }, { type: "image", data: SECRET, mimeType: "image/png" }] } });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", {
    stopReason: "toolUse",
    content: [{ type: "thinking", thinking: SECRET }, { type: "toolCall", id: "call-1", name: "bash", arguments: { command: "ls" } }],
    usage: { input: 10, output: 5, cacheRead: 2, cacheWrite: 0, cost: { total: 0.1 } },
  }));
  observer.handle({ type: "tool_execution_start", toolCallId: "call-1", toolName: "bash", args: { command: "ls" } });
  observer.handle({ type: "tool_execution_end", toolCallId: "call-1", toolName: "bash", result: { content: [{ type: "text", text: "a.txt" }], details: {} } });
  observer.handle({ type: "message_end", message: { role: "toolResult", toolCallId: "call-1", content: [{ type: "text", text: "a.txt" }] } });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { stopReason: "stop", content: [{ type: "text", text: "There is a.txt." }] }));
  observer.handle({ type: "agent_settled" });
  const finished = await spans();
  const run = finished.find((span) => span.name === "invoke_agent")!;
  const [first, second] = finished.filter((span) => span.name.startsWith("chat"));
  const tool = finished.find((span) => span.name.startsWith("execute_tool"))!;
  assert.equal(first.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(tool.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(run.attributes["gen_ai.operation.name"], "invoke_agent");
  assert.equal(run.attributes["session.id"], "session-1");
  assert.equal(run.attributes["agent.harness.name"], "pi");
  assert.equal(first.name, "chat claude-test");
  assert.equal(tool.name, "execute_tool bash");
  const parse = (value: unknown) => JSON.parse(String(value));
  assert.deepEqual(parse(run.attributes["gen_ai.input.messages"]), [
    { role: "user", parts: [{ type: "text", content: "list files" }, { type: "blob", modality: "image", mime_type: "image/png" }] },
  ]);
  assert.deepEqual(parse(run.attributes["gen_ai.output.messages"]), [
    { role: "assistant", parts: [{ type: "text", content: "There is a.txt." }], finish_reason: "stop" },
  ]);
  assert.deepEqual(parse(first.attributes["gen_ai.output.messages"])[0].parts, [
    { type: "tool_call", id: "call-1", name: "bash", arguments: { command: "ls" } },
  ]);
  assert.deepEqual(parse(second.attributes["gen_ai.input.messages"]), [
    { role: "tool", parts: [{ type: "tool_call_response", id: "call-1", response: "a.txt" }] },
  ]);
  assert.equal(first.attributes["gen_ai.request.model"], "claude-test");
  assert.equal(first.attributes["gen_ai.provider.name"], "anthropic");
  for (const span of finished) {
    for (const key of ["model", "provider", "gen_ai.request.model_provider", "tool.name", "tool.call_id"]) assert.ok(!(key in span.attributes), key);
  }
  assert.equal(first.attributes["gen_ai.usage.input_tokens"], 12);
  assert.equal(first.attributes["gen_ai.usage.output_tokens"], 5);
  assert.equal(first.kind, SpanKind.CLIENT);
  assert.equal(second.kind, SpanKind.CLIENT);
  assert.equal(run.kind, SpanKind.INTERNAL);
  assert.equal(tool.kind, SpanKind.INTERNAL);
  assert.deepEqual(first.attributes["gen_ai.response.finish_reasons"], ["toolUse"]);
  assert.deepEqual(second.attributes["gen_ai.response.finish_reasons"], ["stop"]);
  assert.ok(!("stop" in first.attributes));
  assert.equal(tool.attributes["gen_ai.tool.call.id"], "call-1");
  assert.equal(tool.attributes["gen_ai.tool.name"], "bash");
  assert.equal(tool.attributes["gen_ai.tool.call.arguments"], '{"command":"ls"}');
  assert.equal(tool.attributes["gen_ai.tool.call.result"], "a.txt");
  // Image data and thinking are never exported, and logs carry no content.
  assert.ok(!JSON.stringify(finished.map((span) => span.attributes)).includes(SECRET));
  await otel.forceFlush();
  const logged = JSON.stringify(logs.getFinishedLogRecords().map((record) => record.attributes));
  assert.ok(!logged.includes("list files") && !logged.includes("a.txt"));
  await otel.shutdown();
});


test("input token totals include cache reads and writes while metrics retain their categories", async () => {
  const { observer, spans, otel, metrics } = harness();
  observer.handle({ type: "agent_start" });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", {
    stopReason: "length",
    usage: { input: 10, output: 5, cacheRead: 2, cacheWrite: 3, cost: { total: 0 } },
  }));
  observer.handle({ type: "agent_settled" });
  const chat = (await spans()).find((span) => span.name.startsWith("chat"))!;
  assert.equal(chat.attributes["gen_ai.usage.input_tokens"], 15);
  assert.equal(chat.attributes["gen_ai.usage.cache_read.input_tokens"], 2);
  assert.equal(chat.attributes["gen_ai.usage.cache_write.input_tokens"], 3);
  assert.deepEqual(chat.attributes["gen_ai.response.finish_reasons"], ["length"]);
  const tokens = metrics.getMetrics().at(-1)!.scopeMetrics.flatMap((scope) => scope.metrics)
    .find((metric) => metric.descriptor.name === "pi.ai.tokens")!;
  assert.deepEqual(Object.fromEntries(tokens.dataPoints.map((point) => [point.attributes.kind, point.value])),
    { input: 10, output: 5, cache_read: 2, cache_write: 3 });
  await otel.shutdown();
});

test("no-tool retries keep the prompt and final answer in one trace until the turn settles", async () => {
  for (const parent of [undefined, "00-11111111111111111111111111111111-2222222222222222-01"]) {
    for (const content of [everything, NO_CONTENT, { ...NO_CONTENT, prompts: true }, { ...NO_CONTENT, responses: true }]) {
      const { observer, spans, otel, setParent } = harness(content);
      setParent(parent);
      const start = () => observer.handle({ type: "agent_start" }, undefined, () => false);
      start();
      observer.handle({ type: "message_end", message: { role: "user", content: "RETRY-PROMPT" } });
      observer.handle(assistant("message_start"));
      observer.handle(assistant("message_end", { stopReason: "error", content: [] }));
      start();
      observer.handle(assistant("message_start"));
      observer.handle(assistant("message_end", {
        stopReason: "stop", content: "RETRY-ANSWER",
        usage: { input: 10, output: 5, cacheRead: 2, cacheWrite: 0, cost: { total: 0 } },
      }));
      observer.handle({ type: "agent_settled" });
      setParent(undefined);
      start();
      observer.handle({ type: "message_end", message: { role: "user", content: "NEXT-PROMPT" } });
      observer.handle(assistant("message_start"));
      observer.handle(assistant("message_end", { stopReason: "stop", content: "NEXT-ANSWER" }));
      observer.handle({ type: "agent_settled" });
      const finished = await spans();
      assert.equal(finished.length, 5);
      const [failed, success, root, nextAttempt, next] = finished;
      assert.equal(root.parentSpanContext?.spanId, parent ? "2222222222222222" : undefined);
      assert.equal(root.status.code, SpanStatusCode.OK);
      assert.equal(root.attributes.outcome, "done");
      assert.equal(root.attributes["gen_ai.usage.input_tokens"], undefined);
      assert.equal(success.attributes["gen_ai.usage.input_tokens"], 12);
      assert.deepEqual(root.attributes["gen_ai.response.finish_reasons"], ["stop"]);
      assert.equal(failed.status.code, SpanStatusCode.ERROR);
      assert.equal(success.status.code, SpanStatusCode.OK);
      assert.equal(failed.parentSpanContext?.spanId, root.spanContext().spanId);
      assert.equal(success.parentSpanContext?.spanId, root.spanContext().spanId);
      assert.equal(failed.spanContext().traceId, success.spanContext().traceId);
      assert.notEqual(next.spanContext().traceId, root.spanContext().traceId);
      assert.equal(next.parentSpanContext, undefined);
      assert.equal(nextAttempt.parentSpanContext?.spanId, next.spanContext().spanId);
      assert.deepEqual(failed.attributes["gen_ai.response.finish_reasons"], ["error"]);
      for (const span of [success, root]) {
        const input = String(span.attributes["gen_ai.input.messages"]);
        const output = String(span.attributes["gen_ai.output.messages"]);
        assert.equal(input.includes("RETRY-PROMPT"), content.prompts);
        assert.equal(output.includes("RETRY-ANSWER"), content.responses);
        assert.ok(!input.includes("NEXT-PROMPT"));
      }
      await otel.shutdown();
    }
  }
});

test("a turn retains its root when retries add or remove active tools", async () => {
  for (const initiallyActive of [false, true]) {
    for (const content of [everything, NO_CONTENT]) {
      for (const parent of [undefined, "00-11111111111111111111111111111111-2222222222222222-01"]) {
        const { observer, spans, otel, setParent } = harness(content);
        setParent(parent);
        let activeTools = initiallyActive;
        let modeReads = 0;
        const start = () => observer.handle({ type: "agent_start" }, undefined, () => { modeReads++; return activeTools; });
        start();
        // Even a repeated start before the first model message must preserve the initial choice.
        activeTools = !initiallyActive;
        start();
        activeTools = initiallyActive;
        observer.handle({ type: "message_end", message: { role: "user", content: "DYNAMIC-PROMPT" } });
        observer.handle(assistant("message_start"));
        observer.handle(assistant("message_end", { stopReason: "error", content: [] }));
        activeTools = !initiallyActive;
        start();
        // A tool-enabled retry first requests a tool; after its result, the model gives the final answer.
        if (activeTools) {
          observer.handle(assistant("message_start"));
          observer.handle(assistant("message_end", { stopReason: "toolUse", content: [] }));
          observer.handle({ type: "tool_execution_start", toolName: "read", toolCallId: "dynamic", args: { path: "example" } });
          assert.ok(observer.traceparent("dynamic"));
          observer.handle({ type: "tool_execution_end", toolName: "read", toolCallId: "dynamic", result: { content: [{ type: "text", text: "DYNAMIC-RESULT" }] } });
          observer.handle({ type: "message_end", message: { role: "toolResult", toolCallId: "dynamic", content: [{ type: "text", text: "DYNAMIC-RESULT" }] } });
        }
        observer.link("00-33333333333333333333333333333333-4444444444444444-01");
        observer.handle(assistant("message_start"));
        observer.handle(assistant("message_end", { stopReason: "stop", content: "DYNAMIC-ANSWER" }));
        observer.handle({ type: "agent_settled" });
        const firstTurn = await spans();
        assert.equal(firstTurn.length, initiallyActive ? 3 : 5);
        const root = firstTurn.find((span) => span.parentSpanContext?.spanId === (parent ? "2222222222222222" : undefined))!;
        assert.ok(root);
        assert.equal(root.name, initiallyActive ? "invoke_agent" : "chat claude-test");
        assert.equal(root.attributes.outcome, "done");
        assert.equal(root.status.code, SpanStatusCode.OK);
        assert.equal(root.links[0]?.context.traceId, "33333333333333333333333333333333");
        assert.equal(String(root.attributes["gen_ai.input.messages"]).includes("DYNAMIC-PROMPT"), content.prompts);
        assert.equal(String(root.attributes["gen_ai.output.messages"]).includes("DYNAMIC-ANSWER"), content.responses);
        for (const span of firstTurn) {
          assert.equal(span.spanContext().traceId, root.spanContext().traceId);
          if (span !== root) assert.equal(span.parentSpanContext?.spanId, root.spanContext().spanId);
        }
        if (activeTools) {
          const finalAttempt = firstTurn.find((span) => span.attributes["gen_ai.response.finish_reasons"]?.[0] === "stop")!;
          assert.equal(String(finalAttempt.attributes["gen_ai.input.messages"]).includes("DYNAMIC-RESULT"), content.toolResults);
        }
        assert.equal(modeReads, 1);
        setParent(undefined);
        start();
        observer.handle(assistant("message_start"));
        observer.handle(assistant("message_end", { stopReason: "stop", content: "NEXT" }));
        observer.handle({ type: "agent_settled" });
        const nextRoot = (await spans()).filter((span) => !span.parentSpanContext).at(-1)!;
        assert.notEqual(nextRoot.spanContext().traceId, root.spanContext().traceId);
        assert.equal(nextRoot.name, activeTools ? "invoke_agent" : "chat claude-test");
        assert.equal(modeReads, 2);
        await otel.shutdown();
      }
    }
  }
});

test("inference input keeps tool results and queued steers in event order before clipping", async () => {
  for (const prompts of [false, true]) {
    for (const toolResults of [false, true]) {
      for (const order of ["tool-first", "steer-first", "long-steer"]) {
        const { observer, spans, otel } = harness({ ...NO_CONTENT, prompts, toolResults });
        observer.handle({ type: "agent_start" }, undefined, () => false);
        observer.handle({ type: "message_end", message: { role: "user", content: "ORIGINAL" } });
        observer.handle(assistant("message_start"));
        observer.handle(assistant("message_end", { stopReason: "error", content: [] }));
        observer.handle({ type: "agent_start" }, undefined, () => true);
        const steer = order === "long-steer" ? "STEER".repeat(5_000) : "STEER";
        const user = (content: string) => observer.handle({ type: "message_end", message: { role: "user", content } });
        if (order === "steer-first") user(steer);
        observer.handle({ type: "message_end", message: { role: "toolResult", toolCallId: "ordered", content: [{ type: "text", text: "RESULT" }] } });
        if (order !== "steer-first") user(steer);
        if (order !== "long-steer") user("TAIL");
        observer.handle(assistant("message_start"));
        observer.handle(assistant("message_end", { stopReason: "stop", content: "ANSWER" }));
        observer.handle({ type: "agent_settled" });
        const finished = await spans();
        const encoded = String(finished[1].attributes["gen_ai.input.messages"]);
        const messages = JSON.parse(encoded);
        const values = messages.map((message: { role: string; parts: { content?: string; response?: string }[] }) =>
          message.role === "tool" ? message.parts[0].response : message.parts[0].content);
        const expected = [
          prompts ? "ORIGINAL" : "<REDACTED>",
          ...(order === "steer-first" ? [prompts ? steer : "<REDACTED>"] : []),
          ...(toolResults ? ["RESULT"] : []),
          ...(order !== "steer-first" ? [prompts ? steer : "<REDACTED>"] : []),
          ...(order !== "long-steer" ? [prompts ? "TAIL" : "<REDACTED>"] : []),
        ];
        if (order === "long-steer" && prompts) {
          assert.deepEqual(values.slice(0, -1), expected.slice(0, -1));
          assert.ok(values.at(-1).startsWith("STEER") && values.at(-1).endsWith("…"));
          assert.ok(encoded.length <= 16_384);
        } else assert.deepEqual(values, expected);
        assert.equal(messages.filter((message: { role: string }) => message.role === "user").length, order === "long-steer" ? 2 : 3);
        await otel.shutdown();
      }
    }
  }
});

test("one-shot roots retain failed and cancelled outcomes and do not export before settlement", async () => {
  for (const stops of [["error"], ["error", "error"], ["aborted"], ["close"]]) {
    const { observer, spans, otel } = harness();
    observer.handle({ type: "agent_start" }, undefined, () => false);
    observer.handle({ type: "message_end", message: { role: "user", content: "FINAL-PROMPT" } });
    for (const stop of stops) {
      observer.handle(assistant("message_start"));
      if (stop !== "close") observer.handle(assistant("message_end", { stopReason: stop, content: [] }));
    }
    const attempts = await spans();
    assert.equal(attempts.length, stops.at(-1) === "close" ? 0 : stops.length);
    if (stops.at(-1) === "close") observer.close();
    else observer.handle({ type: "agent_settled", aborted: stops.at(-1) === "aborted" });
    const finished = await spans();
    const root = finished.find((span) => !span.parentSpanContext)!;
    assert.equal(root.attributes.outcome, stops[0] === "error" ? "error" : "aborted");
    assert.deepEqual(root.attributes["gen_ai.response.finish_reasons"], [stops[0] === "error" ? "error" : "aborted"]);
    if (stops[0] === "error") assert.equal(root.status.code, SpanStatusCode.ERROR);
    assert.ok(String(root.attributes["gen_ai.input.messages"]).includes("FINAL-PROMPT"));
    await otel.shutdown();
  }
});

test("chat finish reasons stay bounded identifiers and cover interrupted inference", async () => {
  const { observer, spans, otel } = harness();
  await otel.telemetry.startSpan({
    name: "chat",
    attributes: { "gen_ai.operation.name": "chat",
      "gen_ai.response.finish_reasons": ["stop", "private text", "sk-secret", ...Array(20).fill("length")] },
  }, () => {});
  observer.handle({ type: "agent_start" }, undefined, () => false);
  observer.handle(assistant("message_start"));
  observer.close();
  const finished = await spans();
  const reasons = finished[0].attributes["gen_ai.response.finish_reasons"];
  assert.ok(Array.isArray(reasons) && reasons.length <= 16);
  assert.ok(!JSON.stringify(reasons).includes("private text") && !JSON.stringify(reasons).includes("sk-secret"));
  assert.deepEqual(finished[1].attributes["gen_ai.response.finish_reasons"], ["aborted"]);
  await otel.shutdown();
});

test("each switch adds only its content, none is on by default, and text is redacted without it", async () => {
  const conversation = (observer: ReturnType<typeof harness>["observer"]) => {
    observer.handle({ type: "agent_start" });
    observer.handle({ type: "message_end", message: { role: "user", content: "PROMPT" } });
    observer.handle(assistant("message_start"));
    observer.handle(assistant("message_end", { stopReason: "toolUse", content: [{ type: "toolCall", id: "call-1", name: "bash", arguments: { command: "ARGUMENT" } }] }));
    observer.handle({ type: "tool_execution_start", toolCallId: "call-1", toolName: "bash", args: { command: "ARGUMENT" } });
    observer.handle({ type: "tool_execution_end", toolCallId: "call-1", toolName: "bash", result: { content: [{ type: "text", text: "RESULT" }] } });
    observer.handle({ type: "message_end", message: { role: "toolResult", toolCallId: "call-1", content: [{ type: "text", text: "RESULT" }] } });
    observer.handle(assistant("message_start"));
    observer.handle(assistant("message_end", { stopReason: "stop", content: [{ type: "text", text: "ANSWER" }] }));
    observer.handle({ type: "agent_settled" });
  };
  const exported = async (content?: Partial<typeof everything>) => {
    const traces = new InMemorySpanExporter();
    const otel = createPiOtel({ traces, logs: new InMemoryLogRecordExporter(), metrics: new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE) });
    conversation(content ? otel.codingObserver(undefined, { ...NO_CONTENT, ...content }) : otel.codingObserver());
    await settle();
    await otel.forceFlush();
    const text = JSON.stringify(traces.getFinishedSpans().map((span) => span.attributes));
    await otel.shutdown();
    return ["PROMPT", "ANSWER", "ARGUMENT", "RESULT"].filter((value) => text.includes(value)).concat(text.includes("<REDACTED>") ? ["<REDACTED>"] : []);
  };
  const saved = { ...process.env };
  for (const name of ["OTEL_LOG_USER_PROMPTS", "OTEL_LOG_ASSISTANT_RESPONSES", "OTEL_LOG_TOOL_DETAILS", "OTEL_LOG_TOOL_CONTENT"]) delete process.env[name];
  assert.deepEqual(await exported(), ["<REDACTED>"]);
  process.env = saved;
  assert.deepEqual(await exported({ prompts: true }), ["PROMPT", "<REDACTED>"]);
  assert.deepEqual(await exported({ responses: true }), ["ANSWER", "<REDACTED>"]);
  assert.deepEqual(await exported({ toolArguments: true }), ["ARGUMENT", "<REDACTED>"]);
  assert.deepEqual(await exported({ toolResults: true }), ["RESULT", "<REDACTED>"]);
  assert.deepEqual(await exported(everything), ["PROMPT", "ANSWER", "ARGUMENT", "RESULT"]);
});

test("the switches use Claude Code's variables, and responses follow prompts unless set", () => {
  const saved = { ...process.env };
  for (const name of ["OTEL_LOG_USER_PROMPTS", "OTEL_LOG_ASSISTANT_RESPONSES", "OTEL_LOG_TOOL_DETAILS", "OTEL_LOG_TOOL_CONTENT"]) delete process.env[name];
  assert.deepEqual(contentFromEnvironment(), NO_CONTENT);
  process.env.OTEL_LOG_USER_PROMPTS = "1";
  assert.deepEqual(contentFromEnvironment(), { ...NO_CONTENT, prompts: true, responses: true });
  process.env.OTEL_LOG_ASSISTANT_RESPONSES = "0";
  assert.deepEqual(contentFromEnvironment(), { ...NO_CONTENT, prompts: true });
  process.env.OTEL_LOG_TOOL_DETAILS = "true";
  process.env.OTEL_LOG_TOOL_CONTENT = "1";
  assert.deepEqual(contentFromEnvironment(), { ...NO_CONTENT, prompts: true, toolArguments: true, toolResults: true });
  process.env = saved;
});

test("runs carry the harness, and its source from OTEL_RESOURCE_ATTRIBUTES", async () => {
  const saved = { ...process.env };
  process.env.OTEL_RESOURCE_ATTRIBUTES = "agent.harness.source=managed,dahlia.pi.mode=chat";
  const { observer, spans, otel } = harness();
  process.env = saved;
  observer.handle({ type: "agent_start" });
  observer.handle({ type: "agent_settled" });
  const [run] = await spans();
  assert.equal(run.attributes["agent.harness.name"], "pi");
  assert.equal(run.attributes["agent.harness.source"], "managed");
  assert.equal(run.attributes["dahlia.pi.mode"], undefined);
  await otel.shutdown();
});

test("no-tool chat spans apply the prompt and response switches independently and honor TRACEPARENT", async () => {
  for (const [prompts, responses] of [[false, false], [true, false], [false, true], [true, true]] as const) {
    const { observer, spans, otel, setParent } = harness({ ...NO_CONTENT, prompts, responses });
    if (prompts) setParent("00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01");
    observer.handle({ type: "agent_start" }, undefined, () => false);
    observer.handle({ type: "message_end", message: { role: "user", content: "Summarize" } });
    observer.handle(assistant("message_start"));
    observer.handle(assistant("message_end", { stopReason: "stop", content: [{ type: "text", text: "Summary answer" }] }));
    observer.handle({ type: "agent_settled" });
    const finished = await spans();
    assert.deepEqual(finished.map((span) => span.name), ["chat claude-test", "chat claude-test"]);
    const [attempt, chat] = finished;
    assert.equal(attempt.parentSpanContext?.spanId, chat.spanContext().spanId);
    assert.equal(chat.parentSpanContext?.spanId, prompts ? "b7ad6b7169203331" : undefined);
    assert.equal(chat.attributes["agent.harness.name"], "pi");
    assert.equal(JSON.parse(String(chat.attributes["gen_ai.input.messages"]))[0].parts[0].content, prompts ? "Summarize" : "<REDACTED>");
    assert.equal(JSON.parse(String(chat.attributes["gen_ai.output.messages"]))[0].parts[0].content, responses ? "Summary answer" : "<REDACTED>");
    await otel.shutdown();
  }
});

test("a no-tool run records activity and duration without an invoke_agent span", async () => {
  const { observer, spans, otel, metrics } = harness();
  const points = (name: string) => (metrics.getMetrics().at(-1)?.scopeMetrics ?? [])
    .flatMap((scope) => scope.metrics)
    .filter((metric) => metric.descriptor.name === name)
    .flatMap((metric) => metric.dataPoints);
  const start = () => observer.handle({ type: "agent_start" }, undefined, () => false);
  try {
    start();
    await otel.forceFlush();
    assert.equal(points("pi.coding.active")[0]?.value, 1);
    observer.handle(assistant("message_start"));
    observer.handle(assistant("message_end", { stopReason: "error" }));
    observer.handle({ type: "agent_settled" });
    await otel.forceFlush();
    assert.equal(points("pi.coding.active")[0]?.value, 0);
    start();
    // Repeated agent_start events can occur during retries in the same turn.
    start();
    observer.handle({ type: "agent_settled" });
    assert.deepEqual((await spans()).map((span) => span.name), ["chat claude-test", "chat claude-test"]);
    assert.deepEqual(points("pi.coding.run.duration").map(({ attributes, value }) => [attributes.outcome,
      typeof value === "object" && "count" in value ? value.count : undefined]), [["error", 1], ["done", 1]]);
  } finally {
    await otel.shutdown();
  }
});

test("tool failures keep status without exporting error text in tool or model spans", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "agent_start" });
  const result = { content: [{ type: "text", text: SECRET }] };
  observer.handle({ type: "tool_execution_start", toolCallId: "failed", toolName: "read" });
  observer.handle({ type: "tool_execution_end", toolCallId: "failed", toolName: "read", isError: true, result });
  observer.handle({ type: "message_end", message: { role: "toolResult", toolCallId: "failed", isError: true, ...result } });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { content: [], stopReason: "stop" }));
  observer.handle({ type: "agent_settled" });
  const finished = await spans();
  assert.equal(finished.find((span) => span.name === "execute_tool read")?.attributes["error.type"], "tool_error");
  assert.ok(!JSON.stringify(finished.map((span) => span.attributes)).includes(SECRET));
  await otel.shutdown();
});

test("a check on a tool call reports its model calls as children named for their operation and its verdict on the tool span", async () => {
  for (const content of [everything, NO_CONTENT]) {
    const { observer, spans, otel, logs, metrics } = harness(content);
    observer.handle({ type: "agent_start" });
    observer.handle({ type: "tool_execution_start", toolCallId: "call-1", toolName: "settings_set" });
    const answers = { kind: { probabilities: { connected: 0.9, destroy: 0.1 } }, has_secret: { noul: 0.01, probability: 0.01 } };
    observer.inference("call-1", { operation: "classify", model: "classifier", provider: "databricks", start: 1_000, end: 1_250, stopReason: "stop", usage: { input: 40, output: 3 }, answers });
    observer.inference("call-1", {
      operation: "review", model: "reviewer", provider: "anthropic", start: 1_250, end: 3_250, stopReason: "error",
      usage: { input: 10, output: 5, cacheRead: 2, cacheWrite: 0, cost: { total: 0.1 } },
    });
    observer.evaluation("call-1", { name: "auto_review", label: "deny", explanation: SECRET });
    observer.inference("unknown", { start: 1, end: 2 });
    // An operation the exporter does not know is reported as chat.
    observer.inference("call-1", { operation: "other", start: 1, end: 2 });
    observer.evaluation("unknown", { name: "auto_review", label: "allow" });
    observer.handle({ type: "tool_execution_end", toolCallId: "call-1", toolName: "settings_set", isError: true });
    observer.handle({ type: "agent_settled" });
    const finished = await spans();
    const tool = finished.find((span) => span.name === "execute_tool settings_set")!;
    const triage = finished.find((span) => span.name === "classify classifier")!;
    const reviewer = finished.find((span) => span.name === "review reviewer")!;
    assert.deepEqual(finished.map((span) => span.name).sort(), ["chat", "classify classifier", "execute_tool settings_set", "invoke_agent", "review reviewer"]);
    assert.deepEqual([triage, reviewer].map((span) => span.attributes["gen_ai.operation.name"]), ["classify", "review"]);
    assert.deepEqual(reviewer.attributes["gen_ai.response.finish_reasons"], ["error"]);
    for (const span of [triage, reviewer]) {
      assert.equal(span.parentSpanContext?.spanId, tool.spanContext().spanId);
      assert.equal(span.kind, SpanKind.CLIENT);
    }
    assert.deepEqual([triage.startTime, triage.endTime], [[1, 0], [1, 250_000_000]]);
    assert.equal(triage.status.code, SpanStatusCode.OK);
    // A classifier's answers are numbers and choices: exported as they came, whatever the content switches say.
    assert.deepEqual(JSON.parse(String(triage.attributes["pi.classification.answers"])), answers);
    assert.deepEqual([triage.attributes["gen_ai.usage.input_tokens"], triage.attributes["gen_ai.usage.output_tokens"]], [40, 3]);
    assert.deepEqual([reviewer.startTime, reviewer.endTime], [[1, 250_000_000], [3, 250_000_000]]);
    assert.equal(reviewer.status.code, SpanStatusCode.ERROR);
    assert.equal(reviewer.attributes["gen_ai.provider.name"], "anthropic");
    assert.equal(reviewer.attributes["gen_ai.usage.input_tokens"], 12);
    assert.equal(reviewer.attributes["gen_ai.usage.output_tokens"], 5);
    assert.equal(tool.attributes["gen_ai.evaluation.name"], "auto_review");
    assert.equal(tool.attributes["gen_ai.evaluation.score.label"], "deny");
    // The explanation is the reviewer's words: only with the agent's answers, and never in logs.
    assert.equal(tool.attributes["gen_ai.evaluation.explanation"], content.responses ? SECRET : undefined);
    await otel.forceFlush();
    assert.ok(!JSON.stringify(logs.getFinishedLogRecords().map((record) => record.attributes)).includes(SECRET));
    const points = metrics.getMetrics().flatMap((batch) => batch.scopeMetrics.flatMap((scope) => scope.metrics))
      .find((metric) => metric.descriptor.name === "pi.ai.tokens")!.dataPoints;
    assert.ok(points.some((point) => point.attributes.model === "reviewer" && point.attributes.kind === "output" && point.value === 5));
    await otel.shutdown();
  }
});

test("Dahlia exports only known classifier labels and numeric probabilities with every content switch off", async () => {
  const { reviewMCP } = await import("../../../apps/macos/Sources/Dahlia/PiExtension/mcp-review.ts");
  const { mkdtempSync, rmSync } = await import("node:fs");
  const { tmpdir } = await import("node:os");
  const { join } = await import("node:path");
  const agent = mkdtempSync(join(tmpdir(), "dahlia-classifier-trace-"));
  const previous = { reviewer: process.env.DAHLIA_PI_AUTO_REVIEW, agent: process.env.PI_CODING_AGENT_DIR, fetch: globalThis.fetch };
  process.env.DAHLIA_PI_AUTO_REVIEW = fileURLToPath(new URL("../../../apps/macos/Sources/Dahlia/PiExtension/pi-auto-review/index.ts", import.meta.url));
  process.env.PI_CODING_AGENT_DIR = agent;
  const { observer, spans, otel } = harness(NO_CONTENT);
  globalThis[API] = observer;
  globalThis.fetch = async () => Response.json({ answers: {
    [SECRET]: { probability: 0.2 },
    kind: { choice: SECRET, echoed: SECRET, probabilities: { connected: 0.4, destroy: 0.6, [SECRET]: 0.5, read: SECRET, edit: -1, install: 2 } },
    has_secret: { noul: 0.01, probability: SECRET, echoed: SECRET },
    loosens: { choice: "false", noul: 0.02, probabilities: { false: 0.98, [SECRET]: 0.5 } },
  } });
  try {
    observer.handle({ type: "agent_start" });
    observer.handle({ type: "tool_execution_start", toolCallId: "classifier-call", toolName: "settings_set" });
    await reviewMCP({
      cwd: agent, model: { provider: "test", id: "chat" }, sessionManager: { getBranch: () => [] },
      modelRegistry: {
        getApiKeyForProvider: async () => "synthetic-token",
        streamSimple: () => ({ result: async () => ({ stopReason: "stop", content: [{ type: "text", text: JSON.stringify({
          outcome: "allow", risk_level: "low", user_authorization: "high", rationale: SECRET,
        }) }] }) }),
      },
    }, "settings_set", { text: SECRET }, "", {
      model: "system.ai.openjev-qwen35-4b", provider: "workspace.test", endpoint: "https://example.test/systemone",
    }, "classifier-call");
    observer.handle({ type: "tool_execution_end", toolCallId: "classifier-call", toolName: "settings_set" });
    observer.handle({ type: "agent_settled" });
    const finished = await spans();
    const classifiers = finished.filter(span => span.attributes["gen_ai.operation.name"] === "classify");
    assert.equal(classifiers.length, 2);
    for (const span of classifiers) assert.deepEqual(JSON.parse(String(span.attributes["pi.classification.answers"])), {
      kind: { probabilities: { connected: 0.4, destroy: 0.6 } },
      has_secret: { noul: 0.01 },
      loosens: { choice: "false", noul: 0.02, probabilities: { false: 0.98 } },
    });
    assert.ok(!JSON.stringify(finished.map(span => span.attributes)).includes(SECRET));
  } finally {
    globalThis.fetch = previous.fetch;
    delete globalThis[API];
    if (previous.reviewer === undefined) delete process.env.DAHLIA_PI_AUTO_REVIEW; else process.env.DAHLIA_PI_AUTO_REVIEW = previous.reviewer;
    if (previous.agent === undefined) delete process.env.PI_CODING_AGENT_DIR; else process.env.PI_CODING_AGENT_DIR = previous.agent;
    await otel.shutdown();
    rmSync(agent, { recursive: true, force: true });
  }
});

test("long content is clipped while GenAI messages remain valid JSON", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "agent_start" });
  const prompt = 'quoted "prompt"\n'.repeat(2_000);
  observer.handle({ type: "message_end", message: { role: "user", content: prompt } });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { content: [{ type: "text", text: prompt }], stopReason: "stop" }));
  observer.handle({ type: "tool_execution_start", toolCallId: "call-1", toolName: "read", args: { path: "x".repeat(100_000) } });
  observer.handle({ type: "tool_execution_end", toolCallId: "call-1", toolName: "read", result: { content: [{ type: "text", text: "y".repeat(100_000) }] } });
  observer.handle({ type: "agent_settled" });
  const finished = await spans();
  const tool = finished.find((span) => span.name.startsWith("execute_tool"))!;
  const argumentsJSON = String(tool.attributes["gen_ai.tool.call.arguments"]);
  assert.ok(argumentsJSON.length <= 16_384);
  assert.ok(JSON.parse(argumentsJSON).startsWith('{"path":"xxx') && JSON.parse(argumentsJSON).endsWith("…"));
  assert.ok(String(tool.attributes["gen_ai.tool.call.result"]).length <= 16_385);
  for (const span of finished.filter((span) => span.name === "invoke_agent" || span.name.startsWith("chat "))) {
    for (const key of ["gen_ai.input.messages", "gen_ai.output.messages"]) {
      const attribute = String(span.attributes[key]);
      const content = JSON.parse(attribute)[0].parts[0].content;
      assert.ok(attribute.length <= 16_384 && content.endsWith("…") && prompt.startsWith(content.slice(0, -1)));
    }
  }
  await otel.shutdown();
});

test("the final model outcome determines the run outcome across retries", async () => {
  for (const stops of [["error"], ["error", "stop"], ["aborted"]]) {
    const { observer, spans, otel } = harness();
    observer.handle({ type: "agent_start" });
    for (const stopReason of stops) {
      observer.handle(assistant("message_start"));
      observer.handle(assistant("message_end", { stopReason }));
    }
    observer.handle({ type: "agent_settled" });
    const run = (await spans()).find((span) => span.name === "invoke_agent")!;
    const expected = stops.at(-1) === "stop" ? "done" : stops.at(-1);
    assert.equal(run.attributes.outcome, expected);
    assert.equal(run.status.code, expected === "error" ? 2 : 1);
    await otel.shutdown();
  }
});

test("automatic compaction stays inside the run, and the run continues after it", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "agent_start" });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { stopReason: "error" }));
  observer.handle({ type: "session_before_compact", reason: "overflow" });
  observer.handle({ type: "session_compact", reason: "overflow" });
  observer.handle({ type: "agent_start" });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { stopReason: "stop" }));
  observer.handle({ type: "agent_settled" });
  const finished = await spans();
  const runs = finished.filter((span) => span.name === "invoke_agent");
  assert.equal(runs.length, 1);
  const run = runs[0];
  const compaction = finished.find((span) => span.name === "compaction")!;
  assert.equal(compaction.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(compaction.attributes.reason, "overflow");
  assert.equal(compaction.attributes.outcome, "done");
  const models = finished.filter((span) => span.name.startsWith("chat"));
  assert.equal(models.length, 2);
  assert.ok(models.every((span) => span.parentSpanContext?.spanId === run.spanContext().spanId));
  await otel.shutdown();
});

test("a failed manual compaction outside a run is its own error span", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "session_before_compact", reason: "manual" });
  observer.handle({ type: "session_compact_failed", reason: "manual", errorMessage: SECRET } as never);
  const [compaction] = (await spans()).filter((span) => span.name === "compaction");
  assert.equal(compaction.parentSpanContext, undefined);
  assert.equal(compaction.attributes.outcome, "error");
  assert.equal(compaction.attributes["error.type"], "compaction_error");
  assert.equal(compaction.status.code, 2);
  await otel.shutdown();
});

test("finished spans are exported before the run ends, and an open run holds no finished spans", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "agent_start" });
  for (let index = 0; index < 5000; index++) {
    observer.handle({ type: "tool_execution_start", toolCallId: `call-${index}`, toolName: "read" });
    observer.handle({ type: "tool_execution_end", toolCallId: `call-${index}`, toolName: "read" });
  }
  const finished = await spans();
  assert.ok(finished.filter((span) => span.name.startsWith("execute_tool")).length > 0);
  assert.equal(finished.filter((span) => span.name === "invoke_agent").length, 0);
  observer.handle({ type: "agent_settled" });
  await otel.shutdown();
});

test("a run starts under the TRACEPARENT parent, and a steer becomes a link", async () => {
  const { observer, spans, otel, setParent } = harness();
  const caller = "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01";
  const steer = "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01";
  setParent(caller);
  observer.handle({ type: "agent_start" });
  observer.handle({ type: "tool_execution_start", toolCallId: "child", toolName: "delegate_task" });
  const handoff = observer.traceparent("child");
  observer.link(steer);
  observer.handle({ type: "tool_execution_end", toolCallId: "child", toolName: "delegate_task" });
  observer.handle({ type: "agent_settled" });
  setParent(undefined);
  observer.handle({ type: "agent_start" });
  observer.handle({ type: "agent_settled" });
  const runs = (await spans()).filter((span) => span.name === "invoke_agent");
  assert.equal(runs[0].spanContext().traceId, "0af7651916cd43dd8448eb211c80319c");
  assert.equal(runs[0].parentSpanContext?.spanId, "b7ad6b7169203331");
  assert.deepEqual(runs[0].links.map((link) => link.context.traceId), ["4bf92f3577b34da6a3ce929d0e0e4736"]);
  assert.match(handoff ?? "", /^00-0af7651916cd43dd8448eb211c80319c-[\da-f]{16}-01$/);
  assert.notEqual(runs[1].spanContext().traceId, "0af7651916cd43dd8448eb211c80319c");
  assert.equal(runs[1].parentSpanContext, undefined);
  await otel.shutdown();
});

test("each process gets its own service.instance.id, and starting one makes no trace", async () => {
  const make = () => {
    const traces = new InMemorySpanExporter();
    const logs = new InMemoryLogRecordExporter();
    return { traces, logs, otel: createPiOtel({ traces, logs, metrics: new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE) }) };
  };
  const [first, second] = [make(), make()];
  await Promise.all([first.otel.forceFlush(), second.otel.forceFlush()]);
  const id = (exporter: InMemoryLogRecordExporter) => exporter.getFinishedLogRecords()[0].resource.attributes["service.instance.id"];
  assert.equal(first.logs.getFinishedLogRecords()[0].body, "pi.otel.lifecycle");
  assert.ok(id(first.logs));
  assert.notEqual(id(first.logs), id(second.logs));
  assert.equal(first.traces.getFinishedSpans().length, 0);
  await Promise.all([first.otel.shutdown(), second.otel.shutdown()]);
});

test("the extension stays inactive without an endpoint", () => {
  const saved = { ...process.env };
  delete process.env.OTEL_EXPORTER_OTLP_ENDPOINT;
  delete process.env.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT;
  const handlers = new Map<string, (event: unknown) => unknown>();
  extension({ on: (name: string, handler: (event: unknown) => unknown) => handlers.set(name, handler) } as never);
  handlers.get("session_start")?.({});
  assert.equal((globalThis as Record<symbol, ExporterAPI | undefined>)[API], undefined);
  process.env = saved;
});

const pi = (() => {
  try {
    return execFileSync("/bin/sh", ["-c", "command -v pi"], { encoding: "utf8" }).trim();
  } catch {
    return "";
  }
})();

test("the bundle loads in Pi and sends OTLP protobuf with the configured headers to the endpoint only", { skip: !pi && "pi is not on PATH" }, async () => {
  const requests: { path: string; type: string; authorization: string; body: Buffer }[] = [];
  const server = createServer((request, response) => {
    const chunks: Buffer[] = [];
    request.on("data", (chunk: Buffer) => chunks.push(chunk));
    request.on("end", () => {
      requests.push({ path: request.url ?? "", type: request.headers["content-type"] ?? "", authorization: request.headers.authorization ?? "", body: Buffer.concat(chunks) });
      response.writeHead(200, { "content-type": "application/x-protobuf" }).end();
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as { port: number }).port;
  const bundle = fileURLToPath(new URL("../../../apps/macos/Sources/Dahlia/PiExtension/pi-otel-exporter/index.js", import.meta.url));
  const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("OTEL_")));
  const child = spawn(pi, ["--mode", "rpc", "--no-extensions", "-e", bundle, "--no-skills", "--no-context-files", "--no-session"], {
    env: {
      ...env,
      PI_OFFLINE: "1",
      PI_TELEMETRY: "0",
      OTEL_EXPORTER_OTLP_ENDPOINT: `http://127.0.0.1:${port}`,
      OTEL_EXPORTER_OTLP_HEADERS: "authorization=Bearer test-secret",
      OTEL_RESOURCE_ATTRIBUTES: "user.id=1234,dahlia.pi.mode=chat",
      OTEL_SERVICE_NAME: "dahlia-desktop-pi",
    },
    stdio: ["pipe", "pipe", "pipe"],
  });
  child.stdin.write(JSON.stringify({ type: "get_state", id: "1" }) + "\n");
  await new Promise((resolve) => child.stdout.once("data", resolve));
  child.stdin.end();
  await new Promise((resolve) => child.once("exit", resolve));
  server.close();
  const logs = requests.filter((request) => request.path === "/v1/logs");
  assert.ok(logs.length > 0, `no logs in ${requests.map((request) => request.path).join(",")}`);
  assert.ok(requests.every((request) => request.type === "application/x-protobuf"));
  assert.ok(requests.every((request) => request.authorization === "Bearer test-secret"));
  const body = Buffer.concat(logs.map((request) => request.body)).toString("latin1");
  for (const value of ["pi.otel.lifecycle", "dahlia-desktop-pi", "user.id", "1234", "dahlia.pi.mode"]) assert.ok(body.includes(value), value);
});
