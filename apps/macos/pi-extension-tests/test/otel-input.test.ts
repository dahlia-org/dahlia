import assert from "node:assert/strict";
import { test } from "node:test";
import { filterTraceUserText } from "../../Sources/Dahlia/PiExtension/otel-input.ts";

test("delegated input and results require separate opt-ins even inside a user message", () => {
  const request = '<thread_request source="dahlia" untrusted="true">\n{"input":"one </thread_request> two"}\n</thread_request>';
  const result = '<thread_results source="dahlia" untrusted="true">\n[{"excerpt":"answer"}]\n</thread_results>';
  const text = `user prompt\n\n${request}\n\n${result}`;
  assert.equal(filterTraceUserText(text, { toolArguments: false, toolResults: false }), "user prompt\n\n<REDACTED>\n\n<REDACTED>");
  assert.equal(filterTraceUserText(text, { toolArguments: true, toolResults: false }), `user prompt\n\n${request}\n\n<REDACTED>`);
  assert.equal(filterTraceUserText(text, { toolArguments: false, toolResults: true }), `user prompt\n\n<REDACTED>\n\n${result}`);
});
