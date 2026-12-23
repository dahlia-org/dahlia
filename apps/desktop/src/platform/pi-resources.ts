export const gatewayFiles = ["databricks-provider.ts", "databricks-models.json", "oauth-callback.ts", "oauth-callback.html"];
export const managedFiles = ["pi-ai.mjs", "gateway.mjs", "volume.mjs", "external-tools.mjs", "mcp-reader.mjs", "web-client.mjs", "steering.mjs", "completion.mjs", "auto-review.mjs", "worker.mjs"];
export const workerFiles = [...gatewayFiles, ...managedFiles, "gateway.ts", "mcp-chat.ts", "mcp-events.ts", "mcp-elicitation.ts", "volume-storage.js"];
