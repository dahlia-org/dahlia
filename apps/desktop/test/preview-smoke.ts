import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import assert from "node:assert/strict";
import { nativeHelper } from "../native";

const project=await mkdtemp("/private/tmp/dahlia-preview-");
const source=`require('node:http').createServer((request,response)=>{
  response.setHeader('Content-Type','text/html');
  response.end('<h1>Preview</h1>');
}).listen(8000);`;
await writeFile(resolve(project,"server.cjs"),source);
const child=Bun.spawn([nativeHelper,"agent-view"],{stdin:"pipe",stdout:"pipe",stderr:"inherit"});
const timeout=setTimeout(()=>child.kill(),15000);
try {
  child.stdin.write(JSON.stringify({project,title:"Dahlia preview smoke",command:"node server.cjs",preview:"/report"})+"\n");
  await child.stdin.flush();
  const result=await child.stdout.getReader().read();
  assert.equal(new TextDecoder().decode(result.value),"ready\n");
  console.log("Agent preview loaded in WebKit");
} finally {
  await child.stdin.end();
  const code=await child.exited;
  clearTimeout(timeout);
  await rm(project,{recursive:true});
  assert.equal(code,0);
  console.log("Agent preview closed on parent disconnect");
}
