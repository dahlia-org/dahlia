import { homedir } from "node:os";
import { join, basename } from "node:path";
import type { Candidate, McpDraft, Source } from "../contract/connections";

type Strings=Record<string,string>;
export type Imported=(
  | {type:"stdio";command:string;args:string[];env:Strings;inherit:string[];cwd?:string}
  | {type:"http";url:string;headers:Strings;bearer?:string;envHeaders:Strings}
) & {allow?:string[];deny:string[]};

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
  if (allow!==undefined && !strings(allow) || !strings(deny)) return;
  if (typeof command==="string" && command.trim() && !url && (!item.type || item.type==="stdio") &&
      strings(args) && pairs(env) && strings(inherit) && (cwd===undefined || typeof cwd==="string" && cwd.startsWith("/"))) {
    return {type:"stdio",command,args,env,inherit,cwd,allow,deny};
  }
  if (item.http_headers_helper!==undefined || item.headersHelper!==undefined || typeof url!=="string" || command || item.type && item.type!=="http" || !URL.canParse(url) ||
      !pairs(headers) || !pairs(envHeaders) || bearer!==undefined && typeof bearer!=="string") return;
  const target=new URL(url);
  if (target.username || target.password || target.protocol!=="https:" &&
      !(target.protocol==="http:" && ["localhost","127.0.0.1","[::1]"].includes(target.hostname))) return;
  return {type:"http",url,headers,bearer,envHeaders,allow,deny};
}

const common=["type","enabled","disabled","enabled_tools","disabled_tools"];
const fields={
  stdio:new Set([...common,"command","args","env","env_vars","cwd"]),
  http:new Set([...common,"url","headers","http_headers","env_http_headers","bearer_token_env_var"]),
};

function describe(source:Source,name:string,item:Record<string,unknown>,config:Imported):Candidate {
  const disabled=item.enabled===false || item.disabled===true;
  const ignored=Object.keys(item).filter(key=>!fields[config.type].has(key) && /^[a-zA-Z_][\w.-]{0,63}$/.test(key));
  const hash=(value:unknown)=>Bun.CryptoHasher.hash("sha256",JSON.stringify(value),"hex");
  const digest=hash([source,name,config,disabled,ignored]);
  // The candidate list can group identical definitions without seeing arguments or credentials.
  const sorted=(pairs:Strings)=>Object.keys(pairs).sort().map(key=>[key,pairs[key]]);
  const normalized=config.type==="stdio" ? {...config,env:sorted(config.env)} :
    {...config,headers:sorted(config.headers),envHeaders:sorted(config.envHeaders)};
  const identity=hash([name,normalized]);
  return {source,name,digest,identity,disabled,ignored,type:config.type,endpoint:endpoint(config)};
}

export function endpoint(config:Imported) {
  return config.type==="http" ? new URL(config.url).origin : basename(config.command);
}

export function importDraft({candidate:{name},config}:{candidate:{name:string};config:Imported}):McpDraft {
  return config.type==="stdio" ?
    {name,type:config.type,command:config.command,args:config.args,env:Object.entries(config.env),inherit:config.inherit} :
    {name,type:config.type,url:config.url,headers:Object.entries(config.headers),envHeaders:Object.entries(config.envHeaders),bearer:config.bearer ?? ""};
}

export function editImport(original:Imported|undefined,draft:McpDraft) {
  function invalid():never { throw new Error("MCP の接続設定を確認してください。"); }
  if (!draft || !["stdio","http"].includes(draft.type) || original && draft.type!==original.type) invalid();
  if (typeof draft.name!=="string" || !validName.test(draft.name))
    throw new Error("サーバー名には半角英数字、ピリオド、ハイフン、アンダースコアを使い、128 文字以内で入力してください。");
  const variable=/^[a-zA-Z_]\w*$/;
  const names=new Set<string>();
  function entries(rows:[string,string][],header=false,reference=false) {
    if (!Array.isArray(rows)) invalid();
    for (const row of rows) {
      if (!strings(row) || row.length!==2) invalid();
      const [key,value]=row;
      const id=header ? key.toLowerCase() : key;
      if (names.has(id)) throw new Error("同じ名前が複数あります。");
      names.add(id);
      if (header ? !/^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(key) || /[\r\n]/.test(value) : !variable.test(key)) invalid();
      if (reference && !variable.test(value)) invalid();
    }
    return Object.fromEntries(rows);
  }
  let config:Imported|undefined;
  if (draft.type==="stdio") {
    if (original && original.type!=="stdio" || !strings([draft.command]) || !strings(draft.args) || !strings(draft.inherit) ||
        draft.inherit.some(key=>!variable.test(key))) invalid();
    config=parse({command:draft.command,args:draft.args,cwd:original?.cwd,env:entries(draft.env),env_vars:draft.inherit});
  } else {
    if (!strings([draft.url,draft.bearer]) || draft.bearer && !variable.test(draft.bearer)) invalid();
    if (draft.bearer) names.add("authorization");
    config=parse({url:draft.url,http_headers:entries(draft.headers,true),env_http_headers:entries(draft.envHeaders,true,true),
      bearer_token_env_var:draft.bearer || undefined});
    if (!config) throw new Error("HTTPS またはローカルの HTTP URL を入力してください。");
  }
  if (!config) invalid();
  return {...config,allow:original?.allow,deny:original?.deny ?? []};
}

const validName=/^[\w.-]{1,128}$/;

export async function importable(source:Source,home=homedir()) {
  if (source!=="Claude" && source!=="Codex") throw new Error("Unknown MCP source");
  const file=Bun.file(join(home,source==="Codex" ? ".codex/config.toml" : ".claude.json"));
  let servers:unknown;
  try {
    if (!await file.exists()) return [];
    servers=source==="Codex" ? (Bun.TOML.parse(await file.text()) as Record<string,unknown>).mcp_servers : (await file.json()).mcpServers;
  } catch { throw new Error(`Cannot read ${source} MCP settings.`); }
  const result:{candidate:Candidate;config:Imported}[]=[];
  if (record(servers)) for (const [name,item] of Object.entries(servers)) {
    if (!record(item) || !validName.test(name)) continue;
    const config=parse(item);
    if (!config) continue;
    // Codex passes templates literally. Escape them once before presenting a Dahlia draft.
    if (source==="Codex") {
      const literal=(text:string)=>text.replaceAll("${",()=>"$${");
      if (config.type==="stdio") {
        config.command=literal(config.command);
        config.args=config.args.map(literal);
      } else config.url=literal(config.url);
      const values=config.type==="stdio" ? config.env : config.headers;
      for (const [key,value] of Object.entries(values)) values[key]=literal(value);
    }
    result.push({candidate:describe(source,name,item,config),config});
  }
  return result;
}
