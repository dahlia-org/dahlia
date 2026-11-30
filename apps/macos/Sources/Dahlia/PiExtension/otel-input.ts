/** A thread tool's arguments and results arrive in Pi as user messages, but require their own trace switches. */
export function filterTraceUserText(text: string, content: { toolArguments: boolean; toolResults: boolean }): string {
  // Dahlia writes the JSON payload on one line. An embedded closing tag in a JSON string is not the envelope boundary.
  return text.replace(/<(thread_request|thread_results) source="dahlia" untrusted="true">\n[^\n]*\n<\/\1>/g, (block, tag) =>
    (tag === "thread_request" ? content.toolArguments : content.toolResults) ? block : "<REDACTED>");
}
