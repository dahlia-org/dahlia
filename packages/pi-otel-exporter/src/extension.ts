import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { createPiOtel, type PiOtel } from "./otel.ts";
import type { CodingEvent, Evaluation, Inference, UserTextFilter } from "./coding.ts";

/**
 * Other extensions in the same Pi process reach the exporter here, synchronously:
 * `globalThis[Symbol.for("pi-otel-exporter")]?.traceparent(toolCallId)` gives the W3C `traceparent` of a running tool
 * call, for work it starts elsewhere, and `.link(traceparent)` links the running run to work that sent it more input.
 * A check on a running tool call reports the model calls it made with `.inference(toolCallId, call)` and its verdict
 * with `.evaluation(toolCallId, result)`.
 * A run reads its parent from `TRACEPARENT` when it starts.
 */
export const API = Symbol.for("pi-otel-exporter");
export interface ExporterAPI {
  traceparent(toolCallId: string): string | undefined;
  link(traceparent: string): void;
  inference(toolCallId: string, call: Inference): void;
  evaluation(toolCallId: string, result: Evaluation): void;
  filterUserText?: UserTextFilter;
}

const EVENTS = [
  "agent_start",
  "agent_settled",
  "message_start",
  "message_update",
  "message_end",
  "tool_execution_start",
  "tool_execution_end",
  "session_before_compact",
  "session_compact",
  "session_compact_failed",
] as const;

/** Pi package entrypoint. Observation only: no tools, prompt changes or control hooks. Inactive without an endpoint. */
export default function extension(pi: ExtensionAPI): void {
  let otel: PiOtel | undefined;
  let observer: ReturnType<PiOtel["codingObserver"]> | undefined;
  const global = globalThis as Record<symbol, ExporterAPI | undefined>;
  pi.on("session_start", () => {
    if (otel || process.env.OTEL_SDK_DISABLED === "true") return;
    if (!process.env.OTEL_EXPORTER_OTLP_ENDPOINT && !process.env.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT) return;
    try {
      otel = createPiOtel();
      const current = otel.codingObserver(() => process.env.TRACEPARENT, undefined,
        (text, content) => global[API]?.filterUserText?.(text, content) ?? text);
      observer = current;
      global[API] = {
        traceparent: (id) => current.traceparent(id),
        link: (value) => current.link(value),
        inference: (id, call) => current.inference(id, call),
        evaluation: (id, result) => current.evaluation(id, result),
      };
    } catch {
      otel = undefined;
      console.error("pi-otel-exporter: invalid configuration; telemetry is disabled.");
    }
  });
  for (const type of EVENTS) {
    pi.on(type, (event: unknown, ctx: { sessionManager?: { getSessionId(): string } } | undefined) => {
      observer?.handle(
        event as CodingEvent,
        () => ctx?.sessionManager?.getSessionId(),
        () => pi.getActiveTools().length > 0,
      );
    });
  }
  pi.on("session_shutdown", async () => {
    observer?.close();
    observer = undefined;
    delete global[API];
    const current = otel;
    otel = undefined;
    await current?.shutdown();
  });
}
