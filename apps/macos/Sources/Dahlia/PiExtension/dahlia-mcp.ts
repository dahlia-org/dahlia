import { createMCPElicitationExtension } from "../pi-shared/pi-mcp-elicitation/index.ts";
import { createMCPEvents } from "../pi-shared/pi-mcp-events/index.ts";
import { confirmInHost } from "./mcp-elicitation-confirm.ts";

// One MCP extension serves both packages: each server's transport handles elicitation, and events run on top of it.
const events = createMCPEvents();

export default async function (pi: any) {
  events.register(pi);
  // An agent follows only during its current turn, including when Stop aborts a read but keeps the chat open.
  if (process.env.DAHLIA_PI_PROFILE === "bot") pi.on("agent_end", () => events.cancelSubscriptions());
  return createMCPElicitationExtension({ confirm: confirmInHost, wrapTransport: events.wrapTransport })(pi);
}
