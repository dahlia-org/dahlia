export const mcpClients = ["mcp.json", "Claude Code", "Codex"] as const;
export type McpClient = typeof mcpClients[number];

export function registration(client:McpClient, write:boolean, command:string, parameters:string[]) {
  const args = write ? [...parameters,"--write"] : parameters;
  if (client === "mcp.json") return JSON.stringify({mcpServers:{dahliaBun:{command,args}}}, null, 2);
  const prefix = client === "Claude Code" ? "claude mcp add --scope user dahliaBun --" : "codex mcp add dahliaBun --";
  const quote = (value:string) => "'" + value.replaceAll("'", "'\\''") + "'";
  return [prefix, ...[command,...args].map(quote)].join(" ");
}
export type McpAccess = "off" | "read" | "write" | "organize";
