import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";

const args = process.argv.slice(2);
let write=false,scope:string|undefined;
while (args.length) {
  const flag=args.shift();
  if (flag==="--write" && !write) write=true;
  else if (flag==="--account" && !scope && args.shift()==="local") scope="local";
  else if ((flag==="--workspace" || flag==="--workspace-id") && !scope && /^[a-f0-9-]{36}$/.test(args[0] ?? "")) scope=args.shift();
  else throw new Error("Usage: dahlia-mcp.ts [--write] [--account local | --workspace-id <id>]");
}
const socket = createConnection(join(homedir(), "Library/Application Support/Dahlia Bun/mcp.sock"));
socket.on("error",()=>{ console.error("Open Dahlia Bun and enable Local MCP."); process.exit(1); });
socket.on("close",()=>process.exit(process.exitCode ?? 0));
socket.on("connect",()=>{
  socket.write((write ? "write" : "read")+(scope && scope!=="local" ? ` ${scope}` : "")+"\n");
  socket.pipe(process.stdout);
  process.stdin.pipe(socket);
});
