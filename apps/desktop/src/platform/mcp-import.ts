import { homedir } from "node:os";
import { join, basename } from "node:path";
import type { Candidate, Source } from "../contract/connections";

type Strings=Record<string,string>;
export type Imported=(
  | {type:"stdio";command:string;args:string[];env:Strings;inherit:string[];cwd?:string}
  | {type:"http";url:string;headers:Strings;bearer?:string;envHeaders:Strings}
) & {allow?:string[];deny:string[];expand?:boolean};

function record(value:unknown):value is Record<string,unknown> {
  return !!value && typeof value==="object" && !Array.isArray(value);
}
function strings(value:unknown):value is string[] {
  return Array.isArray(value) && value.every(item=>typeof item==="string" && !item.includes("\0"));
}
function pairs(value:unknown):value is Strings {
  return record(value) && strings(Object.values(value));
}

function parse(item:Record<string,unknown>):Imported|undefined {
  const {enabled_tools:allow,disabled_tools:deny=[],command,args=[],env={},env_vars:inherit=[],cwd,url,
    http_headers:headers=item.headers ?? {},bearer_token_env_var:bearer,env_http_headers:envHeaders={}}=item;
  if (allow!==undefined && !strings(allow) || !strings(deny) || item.enabled===false) return;
  if (typeof command==="string" && command.trim() && !url && (!item.type || item.type==="stdio") &&
      strings(args) && pairs(env) && strings(inherit) && (cwd===undefined || typeof cwd==="string" && cwd.startsWith("/"))) {
    return {type:"stdio",command,args,env,inherit,cwd,allow,deny};
  }
  if (typeof url!=="string" || command || item.type && item.type!=="http" || !URL.canParse(url) ||
      !pairs(headers) || !pairs(envHeaders) || bearer!==undefined && typeof bearer!=="string") return;
  const target=new URL(url);
  if (target.username || target.password || target.protocol!=="https:" &&
      !(target.protocol==="http:" && ["localhost","127.0.0.1","[::1]"].includes(target.hostname))) return;
  return {type:"http",url,headers,bearer,envHeaders,allow,deny};
}

export async function importable(source:Source,home=homedir()) {
  if (source!=="Claude" && source!=="Codex") throw new Error("Unknown MCP source");
  const file=Bun.file(join(home,source==="Codex" ? ".codex/config.toml" : ".claude.json"));
  if (!await file.exists()) return [];
  let servers:unknown;
  try {
    servers=source==="Codex" ? (Bun.TOML.parse(await file.text()) as Record<string,unknown>).mcp_servers : (await file.json()).mcpServers;
  } catch { throw new Error(`Cannot read ${source} MCP settings.`); }
  const result:{candidate:Candidate;config:Imported}[]=[];
  if (record(servers)) for (const [name,item] of Object.entries(servers)) {
    if (!record(item) || !/^[\w.-]{1,128}$/.test(name)) continue;
    const config=parse(item);
    if (!config) continue;
    if (source==="Claude") config.expand=true;
    const endpoint=config.type==="http" ? new URL(config.url).origin : `stdio · ${basename(config.command)}`;
    const digest=Bun.CryptoHasher.hash("sha256",JSON.stringify([source,name,config]),"hex");
    result.push({candidate:{source,name,endpoint,digest},config});
  }
  return result;
}
