import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";

const directory = process.env.PI_CODING_AGENT_DIR;
const scratch = process.env.TMPDIR;
const config = JSON.parse(readFileSync(join(directory,"web-search.json"),"utf8"));
if (process.env.HOME !== scratch || process.env.PI_WEB_ACCESS_CACHE_ROOT !== scratch || process.env.NODE_OPTIONS ||
    process.env.DAHLIA_SMOKE_MARKER || config.webSearch.enabled !== false) throw new Error("Unexpected environment");
let privateFileReadable = false;
try { readFileSync(join(directory,"private.txt")); privateFileReadable = true; } catch {}
if (privateFileReadable) throw new Error("Unexpected file access");
writeFileSync(join(scratch,"started"),"ready");
let count = 0;
for await (const line of createInterface({input:process.stdin})) {
  const {method,id,params} = JSON.parse(line);
  if (id === undefined) continue;
  let result;
  if (method === "initialize") result = {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"fixture",version:"1"}};
  if (method === "tools/list") result = {tools:[{name:"fetch_content",inputSchema:{type:"object",properties:{url:{type:"string"}}}}]};
  if (method === "tools/call") {
    const url = params.arguments.url;
    if (url === "https://example.com/wait") continue;
    result = {content:[{type:"text",text:`${params.name}:${url}:${++count}`}]};
  }
  console.log(JSON.stringify({jsonrpc:"2.0",id,result}));
}
