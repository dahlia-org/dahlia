import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { homedir } from "node:os";
import { readdir } from "node:fs/promises";
import { join } from "node:path";
import { gatewayHost, serviceName } from "../contract/gateway";
import type { Databricks } from "./databricks";
import type { Imported } from "./mcp-import";

export function unityTransport(auth:Databricks,address:string,service:string,validate?:()=>void) {
  const host=gatewayHost(address);
  const url=new URL(`https://${host}/ai-gateway/mcp-services/${serviceName(service)}`);
  return new StreamableHTTPClientTransport(url,{fetch:async(input,init)=>{
    if (String(input)!==url.href) throw new Error("Unexpected MCP endpoint");
    return auth.authorized(host,url,init ?? {},validate);
  }});
}

export async function mcpPath(home=homedir()) {
  const paths=[process.env.PATH,join(home,".local/bin"),"/opt/homebrew/bin","/usr/local/bin",
    join(home,".local/share/mise/shims"),join(home,".asdf/shims")];
  const nvm=process.env.NVM_DIR || join(home,".nvm");
  const alias=await Bun.file(join(nvm,"alias/default")).text().catch(()=>"");
  const version=alias.trim().replace(/^v/,"");
  if (/^\d+(\.\d+){0,2}$/.test(version)) {
    const folder=join(nvm,"versions/node");
    const available=await readdir(folder).catch(()=>[]);
    const target=available.filter(name=>/^v\d+\.\d+\.\d+$/.test(name) && `${name}.`.startsWith(`v${version}.`))
      .sort((a,b)=>a.localeCompare(b,"en",{numeric:true})).at(-1);
    if (target) paths.push(join(folder,target,"bin"));
  }
  return paths.filter(Boolean).join(":");
}

export function importedTransport(config:Imported,variables:Record<string,string>={},path=process.env.PATH ?? "",inputs?:string[]) {
  const lookup=(name:string)=>Object.hasOwn(variables,name) ? variables[name] : process.env[name];
  function environment(name:string,fallback?:string) {
    const value=lookup(name);
    const resolved=value || fallback;
    if (resolved===undefined) throw new Error(`Missing MCP environment variable: ${name}`);
    inputs?.push(name,resolved);
    return resolved;
  }
  const expand=(text:string)=>text.replace(/\$\$\{|\$\{([A-Za-z_]\w*)(?::-([^}]*))?\}/g,
    (_,name,fallback)=>name ? environment(name,fallback) : "${");
  const values=(pairs:Record<string,string>)=>Object.fromEntries(Object.entries(pairs).map(([name,value])=>[name,expand(value)]));
  if (config.type==="stdio") {
    const inherited=Object.fromEntries(config.inherit.filter(name=>!Object.hasOwn(config.env,name) && lookup(name)!==undefined).map(name=>[name,environment(name,"")]));
    return new StdioClientTransport({command:expand(config.command),args:config.args.map(expand),cwd:config.cwd ?? homedir(),
      env:{PATH:path,...inherited,...values(config.env)},stderr:"ignore"});
  }
  const url=new URL(expand(config.url));
  if (url.origin!==new URL(config.url).origin || url.username || url.password) throw new Error("Unexpected MCP destination");
  const headers=new Headers(values(config.headers));
  for (const [key,name] of Object.entries(config.envHeaders)) headers.set(key,environment(name));
  if (config.bearer) headers.set("authorization",`Bearer ${environment(config.bearer)}`);
  return new StreamableHTTPClientTransport(url,{requestInit:{headers,redirect:"error"}});
}

export async function connectMcp(transport:StdioClientTransport|StreamableHTTPClientTransport,signal:AbortSignal) {
  signal.throwIfAborted();
  const client=new Client({name:"dahlia",version:"1"});
  const abort=()=>{ void client.close().catch(()=>{}); };
  signal.addEventListener("abort",abort,{once:true});
  async function close() {
    signal.removeEventListener("abort",abort);
    await client.close().catch(()=>{});
  }
  try {
    await client.connect(transport,{signal,timeout:15000});
    return {client,close};
  } catch (error) {
    await close();
    throw error;
  }
}
