import { McpClient, StreamableHttpTransport } from "@earendil-works/pi-mcp";
import { join } from "node:path";
import { intakeConnections } from "./gateway.mjs";
import { gatewayFile, isGateway, serviceName } from "../src/contract/gateway.ts";
import { mcpReader, pageTransport } from "./mcp-reader.mjs";

export async function externalTools({host,service,registration,server,interactiveMcp,pages}, workspaces, runtime, dir, {filterTools,review,observe,page}) {
  const config = workspaces.get(host);
  if (!isGateway(host) || !config?.services.includes(serviceName(service))) throw new Error("Service not enabled");
  const intake=registration!==undefined;
  if (intake && !intakeConnections(workspaces).some(item=>item.host===host && item.service===service &&
    item.registration===registration && item.server===server)) throw new Error("Source changed");
  const client = new McpClient({name:"Dahlia",version:"1",requestTimeoutMs:30_000});
  const reader = interactiveMcp===true && !intake ? mcpReader(client,service) : undefined;
  let revoked=false;
  function revokeService() {
    if (!revoked) {
      revoked=true;
      reader?.close();
    }
    throw new Error("Service changed");
  }
  async function checkService(signal) {
    signal?.throwIfAborted();
    const current = await Bun.file(join(dir,gatewayFile(host,config.managed))).json().catch(revokeService);
    const registration=current?.registrations?.[service] ?? current?.revision;
    const expected=config.registrations[service];
    if (registration!==expected && !(intake && registration && expected?.startsWith(registration+":"))) revokeService();
    if (revoked || current?.revision!==config.revision || !Array.isArray(current?.services) || !current.services.includes(service)) revokeService();
    signal?.throwIfAborted();
  }
  const url = `https://${host}/ai-gateway/mcp-services/${service}`;
  const transport = new StreamableHttpTransport({
    url, openGetStream:false, maxMessageBytes:4_194_304, reconnect:{maxRetries:0},
    async fetch(input,init) {
      if (String(input)!==url) throw new Error("Unexpected MCP destination");
      const token = (await runtime.getAuth(host))?.auth.apiKey;
      if (!token) revokeService();
      await checkService(init.signal);
      const headers = new Headers(init.headers);
      headers.set("authorization",`Bearer ${token}`);
      return fetch(url,{...init,headers,redirect:"error"});
    },
  });
  const tools = [];
  async function execute(name,args,signal,call) {
    await checkService(signal);
    if (!await review(name,args,signal)) throw new Error("Action declined. Do not retry.");
    await checkService(signal);
    let result, text;
    try {
      result = await call(args,signal);
      await checkService(signal);
      text = JSON.stringify(result);
      if (text.length>128_000) throw new Error("Action ran but response is too large. Do not repeat the action.");
    } catch (error) {
      if (intake) await observe(name,{input:args,failed:true},signal);
      throw error;
    }
    if (intake && !await observe(name,{input:args,result,failed:result.isError===true},signal)) throw new Error("Intake interrupted");
    return {content:[{type:"text",text}],details:{}};
  }
  function add(name,description,parameters,call) {
    tools.push({name:`external_${tools.length}`,label:name,description:`Pi / ${host} / ${service}: ${name}. ${description ?? ""}`,parameters,
      execute:(_,args,signal)=>execute(name,args,signal,call),
    });
  }
  function close() {
    reader?.close();
    return client.close();
  }
  try {
    const connection = reader && pages===true && page ? pageTransport(transport,service,page,checkService) : transport;
    const {capabilities} = await client.connect(reader ? reader.wrap(connection) : connection);
    if (capabilities.tools) {
      const catalog=await client.listTools();
      const candidates=intake ? catalog.filter(tool=>tool.annotations?.readOnlyHint===true && tool.annotations?.destructiveHint!==true) : catalog;
      const allowed=intake && new Set(await filterTools(candidates.map(tool=>tool.name)));
      for (const tool of candidates) {
        if (allowed && !allowed.has(tool.name)) continue;
        add(tool.name,tool.description,tool.inputSchema,(args,signal)=>client.callTool(tool.name,args,{signal}));
      }
    }
    if (!intake && capabilities.resources) {
      const empty = {type:"object",properties:{},additionalProperties:false};
      if (!reader) add("resources/list","List resources",empty,(_,signal)=>client.listResources({signal}));
      add("resources/templates/list","List resource templates",empty,(_,signal)=>client.listResourceTemplates({signal}));
      if (!reader) add("resources/read","Read resource",{type:"object",properties:{uri:{type:"string"}},required:["uri"],additionalProperties:false},
        ({uri},signal)=>client.readResource(uri,{signal}));
    }
    if (reader) tools.push(...reader.tools(capabilities,execute));
    if (!tools.length) throw new Error("Service has no tools");
    return {tools,close};
  } catch (error) {
    await close();
    throw error;
  }
}
