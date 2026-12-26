import catalog from "../../../../packages/pi-shared/databricks-models.json";

export function supportsPiModel(service:string,apis?:string[]) {
  const name=service.split(".").at(-1)!;
  return catalog.templates.some(template=>template.gatewayApi && (!apis || apis.includes(template.gatewayApi)) &&
    new Bun.Glob(template.match).match(name));
}

export const gatewayFiles = ["databricks-provider.ts", "databricks-models.json", "oauth-callback.ts", "oauth-callback.html"];
export const managedFiles = ["pi-ai.mjs", "gateway.mjs", "volume.mjs", "external-tools.mjs", "mcp-reader.mjs", "web-client.mjs", "steering.mjs", "completion.mjs", "auto-review.mjs", "worker.mjs"];
export const workerFiles = [...gatewayFiles, ...managedFiles, "gateway.ts", "mcp-chat.ts", "mcp-events.ts", "mcp-elicitation.ts", "volume-storage.js"];
