import { randomUUID } from "node:crypto";
import {
  TracerProvider,
  BatchSpanProcessor,
  type SpanExporter,
} from "@opentelemetry/sdk-trace";
import {
  MeterProvider,
  PeriodicExportingMetricReader,
  type PushMetricExporter,
} from "@opentelemetry/sdk-metrics";
import {
  LoggerProvider,
  BatchLogRecordProcessor,
  type LogRecordExporter,
} from "@opentelemetry/sdk-logs";
import { resourceFromAttributes } from "@opentelemetry/resources";
import { OTLPTraceExporter } from "@opentelemetry/exporter-trace-otlp-proto";
import { OTLPMetricExporter } from "@opentelemetry/exporter-metrics-otlp-proto";
import { OTLPLogExporter } from "@opentelemetry/exporter-logs-otlp-proto";
import { ExportResultCode, type ExportResult } from "@opentelemetry/core";
import { SeverityNumber } from "@opentelemetry/api";
import { OtelAdapter } from "./adapter.ts";
import {
  SPANS,
  pick,
  safeSpan,
  metricAttributes,
  eventAttributes,
  errorCategory,
  valueSafe,
} from "./privacy.ts";
import { codingObserver } from "./coding.ts";

export const VERSION = "0.1.0";
const SCOPE = "pi-otel-exporter";

/** Test seam: in-memory exporters instead of OTLP/HTTP. */
export interface Exporters {
  traces: SpanExporter;
  metrics: PushMetricExporter;
  logs: LogRecordExporter;
}

function endpoint(signal: string): string {
  const value =
    process.env[`OTEL_EXPORTER_OTLP_${signal.toUpperCase()}_ENDPOINT`] ??
    `${(process.env.OTEL_EXPORTER_OTLP_ENDPOINT ?? "").replace(/\/$/, "")}/v1/${signal}`;
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new Error("Invalid OTLP endpoint.");
  }
  if (
    !["http:", "https:"].includes(url.protocol) ||
    url.username ||
    url.password ||
    url.search ||
    url.hash
  ) {
    throw new Error(
      "OTLP requires HTTP(S) without embedded credentials, query or fragment; use OTEL headers for authentication.",
    );
  }
  return url.href;
}

/** `OTEL_RESOURCE_ATTRIBUTES` pairs whose key and value are short identifiers; anything else is dropped. */
function environmentResource(): Record<string, string> {
  return Object.fromEntries(
    (process.env.OTEL_RESOURCE_ATTRIBUTES ?? "").split(",").flatMap((part) => {
      const at = part.indexOf("=");
      if (at < 1) return [];
      try {
        const key = decodeURIComponent(part.slice(0, at).trim());
        const value = decodeURIComponent(part.slice(at + 1).trim());
        return /^[\w.]{1,64}$/.test(key) && valueSafe(value) && key !== "service.instance.id" ? [[key, value]] : [];
      } catch {
        return [];
      }
    }),
  );
}

export function createPiOtel(exporters?: Exporters) {
  const name = process.env.OTEL_SERVICE_NAME ?? "pi-coding-agent";
  if (!valueSafe(name)) throw new Error("Invalid service name. Use a short, non-sensitive identifier.");
  const resource = resourceFromAttributes({
    ...environmentResource(),
    "service.name": name,
    // One per process: Pi processes that run at once must not share a metric time series.
    "service.instance.id": randomUUID(),
    "telemetry.sdk.name": SCOPE,
    "telemetry.sdk.version": VERSION,
  });
  const interval = Number(process.env.OTEL_METRIC_EXPORT_INTERVAL ?? 15000);
  if (!Number.isFinite(interval) || interval < 1000)
    throw new Error("OTEL_METRIC_EXPORT_INTERVAL must be at least 1000 milliseconds.");
  const exporterError = { report: (_signal: string) => undefined as void };
  const checked =
    (signal: string, callback: (result: ExportResult) => void) =>
    (result: ExportResult) => {
      if (result.code !== ExportResultCode.SUCCESS) {
        exporterError.report(signal);
        // Prevent SDK diagnostics from exposing raw backend/authentication error text.
        callback({ code: result.code, error: new Error("OTLP export failed.") });
      } else callback(result);
    };
  const metricExporter = exporters?.metrics ?? new OTLPMetricExporter({ url: endpoint("metrics"), timeoutMillis: 5000 });
  const meters = new MeterProvider({
    resource,
    readers: [
      new PeriodicExportingMetricReader({
        exporter: {
          export: (data, callback) => {
            metricExporter.export(data, checked("metrics", callback));
          },
          forceFlush: () => metricExporter.forceFlush(),
          shutdown: () => metricExporter.shutdown(),
          selectAggregationTemporality: (kind) =>
            metricExporter.selectAggregationTemporality?.(kind) ?? 1,
        },
        exportIntervalMillis: interval,
        exportTimeoutMillis: Math.min(interval, 5000),
      }),
    ],
  });
  const meter = meters.getMeter(SCOPE, VERSION);
  const exportErrors = meter.createCounter("pi.otel.export.errors");
  exporterError.report = (signal) => {
    exportErrors.add(1, { signal });
  };
  const traceExporter = exporters?.traces ?? new OTLPTraceExporter({ url: endpoint("traces"), timeoutMillis: 5000 });
  const tracers = new TracerProvider({
    resource,
    spanProcessors: [
      new BatchSpanProcessor({
        exporter: {
          export: (spans, callback) => {
            traceExporter.export(spans.map(safeSpan), checked("traces", callback));
          },
          shutdown: () => traceExporter.shutdown(),
          forceFlush: () => traceExporter.forceFlush?.() ?? Promise.resolve(),
        },
        maxQueueSize: 512,
        maxExportBatchSize: 128,
        scheduledDelayMillis: 1000,
        exportTimeoutMillis: 5000,
      }),
    ],
  });
  const logExporter = exporters?.logs ?? new OTLPLogExporter({ url: endpoint("logs"), timeoutMillis: 5000 });
  const logs = new LoggerProvider({
    resource,
    processors: [
      new BatchLogRecordProcessor({
        exporter: {
          export: (records, callback) => {
            logExporter.export(records, checked("logs", callback));
          },
          shutdown: () => logExporter.shutdown(),
          forceFlush: () => logExporter.forceFlush?.() ?? Promise.resolve(),
        },
        maxQueueSize: 512,
        maxExportBatchSize: 128,
        scheduledDelayMillis: 1000,
        exportTimeoutMillis: 5000,
      }),
    ],
  });
  const logger = logs.getLogger(SCOPE, VERSION);
  const telemetry = new OtelAdapter({
    tracer: tracers.getTracer(SCOPE, VERSION),
    meter,
    metricAttributes,
    onEvent: (name, attributes, context) => {
      const safe = eventAttributes(name, attributes);
      if (safe) logger.emit({ body: name, severityNumber: SeverityNumber.INFO, attributes: safe, context });
    },
    // One fixed-text log per finished span, correlated with its trace.
    onEnd: ({ name, attributes, status, context, native }) => {
      if (!SPANS[name]) return;
      const safe = pick(attributes, SPANS[name]);
      if (status.status === "error") {
        safe["error.type"] = errorCategory(status.error?.name);
        native.setAttribute("error.type", safe["error.type"]);
      }
      logger.emit({
        body: name + ".completed",
        severityNumber: status.status === "error" ? SeverityNumber.ERROR : SeverityNumber.INFO,
        attributes: safe,
        context,
      });
    },
  });
  void telemetry.startSpan({ name: "pi.otel.lifecycle", attributes: { event: "started" } }, () => undefined);
  let closing: Promise<void> | undefined;
  return {
    telemetry,
    codingObserver: (parent?: () => string | undefined) => codingObserver(telemetry, meter, parent),
    async forceFlush() {
      await Promise.allSettled([
        tracers.forceFlush({ timeoutMillis: 5000 }),
        meters.forceFlush({ timeoutMillis: 5000 }),
        logs.forceFlush({ timeoutMillis: 5000 }),
      ]);
    },
    shutdown() {
      closing ??= (async () => {
        await telemetry.startSpan({ name: "pi.otel.lifecycle", attributes: { event: "stopped" } }, () => undefined);
        await Promise.allSettled([tracers.shutdown(), meters.shutdown({ timeoutMillis: 5000 }), logs.shutdown()]);
      })();
      return closing;
    },
  };
}
export type PiOtel = ReturnType<typeof createPiOtel>;
