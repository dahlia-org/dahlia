import { McpClient, StdioTransport } from "@earendil-works/pi-mcp";

const {agent, node, entry, profile, scratch} = await Bun.stdin.json();
const client = new McpClient({name:"Dahlia",version:"1",requestTimeoutMs:35_000});
const transport = new StdioTransport({
  command:"/usr/bin/sandbox-exec",
  args:["-f",profile,"-D",`NODE=${node}`,"-D",`AGENT=${agent}`,"-D",`TMP=${scratch}`,node,entry],
  cwd:scratch,inheritEnv:false,
  env:{HOME:scratch,TMPDIR:scratch,PI_CODING_AGENT_DIR:agent,PI_WEB_ACCESS_CACHE_ROOT:scratch,PATH:"/usr/bin:/bin"},
  maxMessageBytes:4_194_304,maxStderrBytes:4096,
});
const controller = new AbortController();
const {signal} = controller;
async function stop() {
  if (signal.aborted) return;
  controller.abort();
  try { await client.close(); } finally { process.exit(0); }
}
process.once("disconnect",stop);
process.once("SIGTERM",stop);
try {
  await client.connect(transport);
  const catalog = await client.listTools({signal});
  process.on("message",async ({name,args}) => {
    if (signal.aborted) return;
    try {
      if (!catalog.some(item => item.name === name)) throw new Error();
      const result = await client.callTool(name,args,{signal});
      const text = result.content.filter(item => item.type === "text").map(item => item.text).join("\n");
      if (result.isError || !text || text.length > 128_000) throw new Error();
      if (!signal.aborted) process.send({text});
    } catch { if (!signal.aborted) process.send({failed:true}); }
  });
  process.send({ready:true});
} catch { await stop(); }
