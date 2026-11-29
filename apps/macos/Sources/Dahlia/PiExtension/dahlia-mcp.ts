import { createMCPElicitationExtension } from "./pi-mcp-elicitation/index.ts";
import { createMCPEvents } from "./pi-mcp-events/index.ts";
import { confirmInHost } from "./mcp-elicitation-confirm.ts";

// One MCP extension serves both packages: each server's transport handles elicitation, and events run on top of it.
const events = createMCPEvents();

export default async function (pi: any) {
  events.register(pi);
  return createMCPElicitationExtension({ confirm: confirmInHost, wrapTransport: events.wrapTransport })(pi);
}
