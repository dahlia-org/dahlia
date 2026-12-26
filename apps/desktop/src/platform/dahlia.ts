import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { CallToolRequestSchema, ListToolsRequestSchema } from "@modelcontextprotocol/sdk/types.js";
import type { Databricks } from "./databricks";
import { connectMcp, unityTransport } from "./mcp-client";

const usage=`dahlia auth token <workspace-host>
dahlia mcp proxy <workspace-host> <catalog.schema.service>`;

export async function proxy(auth:Databricks,host:string,service:string) {
  const controller=new AbortController();
  const upstream=await connectMcp(unityTransport(auth,host,service),controller.signal);
  const server=new Server({name:"dahlia",version:"1"},{capabilities:{tools:{}}});
  server.setRequestHandler(ListToolsRequestSchema,({params},{signal})=>upstream.client.listTools(params,{signal}));
  server.setRequestHandler(CallToolRequestSchema,({params},{signal})=>upstream.client.callTool(params,undefined,{signal}));
  server.onclose=()=>controller.abort();
  process.stdin.once("end",()=>void server.close());
  try { await server.connect(new StdioServerTransport()); }
  catch (error) { await upstream.close(); throw error; }
}

export async function runCli(auth:Databricks,args:string[]) {
  try {
    const [group,command,host,service]=args;
    if (group==="auth" && command==="token" && args.length===3) console.log(await auth.token(host));
    else if (group==="mcp" && command==="proxy" && args.length===4) await proxy(auth,host,service);
    else if (!args.length || group==="--help") console.log(usage);
    else { console.error(usage); process.exitCode=2; }
  } catch {
    console.error("Check the workspace, service and Databricks sign-in in Dahlia.");
    process.exitCode=1;
  }
}
