import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { createServer } from "node:http";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { InMemorySpanExporter } from "@opentelemetry/sdk-trace";
import { InMemoryLogRecordExporter } from "@opentelemetry/sdk-logs";
import { AggregationTemporality, InMemoryMetricExporter } from "@opentelemetry/sdk-metrics";
import { createPiOtel } from "../src/otel.ts";
import extension, { API, type ExporterAPI } from "../src/extension.ts";

const SECRET = "PRIVATE-MARKER-prompt-text";
// Spans end a few microtasks after their callback settles.
const settle = () => new Promise((resolve) => setImmediate(resolve));

function harness() {
  const traces = new InMemorySpanExporter();
  const logs = new InMemoryLogRecordExporter();
  const metrics = new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE);
  const otel = createPiOtel({ traces, logs, metrics });
  let parent: string | undefined;
  const observer = otel.codingObserver(() => parent);
  return {
    otel,
    observer,
    setParent: (value: string | undefined) => { parent = value; },
    spans: async () => {
      await settle();
      await otel.forceFlush();
      return traces.getFinishedSpans().filter((span) => span.name !== "pi.otel.lifecycle");
    },
    logs,
  };
}

const assistant = (type: string, extra: object = {}) => ({
  type,
  message: { role: "assistant", provider: "anthropic", model: "claude-test", content: SECRET, ...extra },
});

test("a run nests model and tool spans, with GenAI attributes and no content", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "agent_start" });
  observer.handle(assistant("message_start"));
  observer.handle(assistant("message_end", { stopReason: "toolUse", usage: { input: 10, output: 5, cacheRead: 2, cacheWrite: 0, cost: { total: 0.1 } } }));
  observer.handle({ type: "tool_execution_start", toolCallId: "call-1", toolName: "bash", args: SECRET } as never);
  observer.handle({ type: "tool_execution_end", toolCallId: "call-1", toolName: "bash", isError: true, result: SECRET } as never);
  observer.handle({ type: "agent_settled" });
  const finished = await spans();
  const run = finished.find((span) => span.name === "pi.coding.run")!;
  const model = finished.find((span) => span.name === "pi.coding.model")!;
  const tool = finished.find((span) => span.name === "pi.coding.tool")!;
  assert.equal(model.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(tool.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(run.attributes["gen_ai.operation.name"], "invoke_agent");
  assert.equal(model.attributes["gen_ai.request.model"], "claude-test");
  assert.equal(model.attributes["gen_ai.usage.input_tokens"], 10);
  assert.equal(model.attributes["gen_ai.usage.output_tokens"], 5);
  assert.equal(tool.attributes["gen_ai.tool.name"], "bash");
  assert.equal(tool.attributes["error.type"], "tool_error");
  assert.ok(!JSON.stringify(finished.map((span) => span.attributes)).includes(SECRET));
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
    const run = (await spans()).find((span) => span.name === "pi.coding.run")!;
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
  const runs = finished.filter((span) => span.name === "pi.coding.run");
  assert.equal(runs.length, 1);
  const run = runs[0];
  const compaction = finished.find((span) => span.name === "pi.coding.compaction")!;
  assert.equal(compaction.parentSpanContext?.spanId, run.spanContext().spanId);
  assert.equal(compaction.attributes.reason, "overflow");
  assert.equal(compaction.attributes.outcome, "done");
  const models = finished.filter((span) => span.name === "pi.coding.model");
  assert.equal(models.length, 2);
  assert.ok(models.every((span) => span.parentSpanContext?.spanId === run.spanContext().spanId));
  await otel.shutdown();
});

test("a failed manual compaction outside a run is its own error span", async () => {
  const { observer, spans, otel } = harness();
  observer.handle({ type: "session_before_compact", reason: "manual" });
  observer.handle({ type: "session_compact_failed", reason: "manual", errorMessage: SECRET } as never);
  const [compaction] = (await spans()).filter((span) => span.name === "pi.coding.compaction");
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
  assert.ok(finished.filter((span) => span.name === "pi.coding.tool").length > 0);
  assert.equal(finished.filter((span) => span.name === "pi.coding.run").length, 0);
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
  const runs = (await spans()).filter((span) => span.name === "pi.coding.run");
  assert.equal(runs[0].spanContext().traceId, "0af7651916cd43dd8448eb211c80319c");
  assert.equal(runs[0].parentSpanContext?.spanId, "b7ad6b7169203331");
  assert.deepEqual(runs[0].links.map((link) => link.context.traceId), ["4bf92f3577b34da6a3ce929d0e0e4736"]);
  assert.match(handoff ?? "", /^00-0af7651916cd43dd8448eb211c80319c-[\da-f]{16}-01$/);
  assert.notEqual(runs[1].spanContext().traceId, "0af7651916cd43dd8448eb211c80319c");
  assert.equal(runs[1].parentSpanContext, undefined);
  await otel.shutdown();
});

test("each process gets its own service.instance.id", async () => {
  const first = createPiOtel({ traces: new InMemorySpanExporter(), logs: new InMemoryLogRecordExporter(), metrics: new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE) });
  const traces = new InMemorySpanExporter();
  const second = createPiOtel({ traces, logs: new InMemoryLogRecordExporter(), metrics: new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE) });
  await settle();
  await second.forceFlush();
  const firstTraces = new InMemorySpanExporter();
  const third = createPiOtel({ traces: firstTraces, logs: new InMemoryLogRecordExporter(), metrics: new InMemoryMetricExporter(AggregationTemporality.CUMULATIVE) });
  await settle();
  await third.forceFlush();
  const id = (exporter: InMemorySpanExporter) => exporter.getFinishedSpans()[0].resource.attributes["service.instance.id"];
  assert.ok(id(traces));
  assert.notEqual(id(traces), id(firstTraces));
  await Promise.all([first.shutdown(), second.shutdown(), third.shutdown()]);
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
  const traces = requests.filter((request) => request.path === "/v1/traces");
  assert.ok(traces.length > 0, `no traces in ${requests.map((request) => request.path).join(",")}`);
  assert.ok(traces.every((request) => request.type === "application/x-protobuf"));
  assert.ok(requests.every((request) => request.authorization === "Bearer test-secret"));
  const body = Buffer.concat(traces.map((request) => request.body)).toString("latin1");
  for (const value of ["pi.otel.lifecycle", "dahlia-desktop-pi", "user.id", "1234", "dahlia.pi.mode"]) assert.ok(body.includes(value), value);
});
