import { appendFileSync } from "node:fs";
import { modelReply } from "./pi-gateway-response.mjs";

globalThis.WebSocket = class { constructor() { throw new Error("Only fixture SSE is available"); } };
globalThis.fetch = async (input,init) => {
  const request=new Request(input,init);
  const {origin,pathname}=new URL(request.url);
  const anthropic=pathname==="/ai-gateway/anthropic/v1/messages";
  if (origin!=="https://fixture.cloud.databricks.com" || !anthropic && pathname!=="/ai-gateway/codex/v1/responses" ||
      request.headers.get("authorization")!=="Bearer test-access") throw new Error(`Unexpected request: ${request.url}`);
  const body=await request.json();
  appendFileSync(process.env.DAHLIA_TEST_CAPTURE,JSON.stringify({pathname,body})+"\n");
  return modelReply(anthropic,body.model,"こんにちは！");
};
