import { copyFile, mkdir, mkdtemp, readdir, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { webWorker } from "../src/platform/web-worker";
import { webSettingsStore } from "../src/storage/web-settings";

export async function exerciseWebWorker(bun:string,client:string,profile:string) {
  const directory = await realpath(await mkdtemp(join(tmpdir(),"dahlia-web-")));
  const controller = new AbortController();
  try {
    const modules = join(directory,"npm/node_modules/pi-web-access/dist");
    await mkdir(modules,{recursive:true});
    const entry = join(modules,"mcp-cli.mjs");
    await copyFile(join(import.meta.dir,"fixtures/web-standalone.mjs"),entry);
    await writeFile(join(directory,"private.txt"),"unavailable");
    webSettingsStore(directory).save({search:false,keys:{}});
    const open = webWorker({bun,client:async()=>client,profile,directory});
    const call = await open(entry,controller.signal);
    const url = "https://example.com/";
    for (const count of [1,2]) {
      const text = await call("fetch_content",{url},()=>controller.signal.throwIfAborted());
      if (text !== `fetch_content:${url}:${count}`) throw new Error("Unexpected web result");
    }
    const pending = call("fetch_content",{url:url+"wait"},()=>{});
    controller.abort();
    if (await pending.then(()=>true,()=>false)) throw new Error("Interrupted web request was delivered");
    const deadline = Date.now()+5000;
    while ((await readdir(directory)).some(item=>item.startsWith("web-access-runtime-"))) {
      if (Date.now() > deadline) throw new Error("Web scratch remained after cancellation");
      await Bun.sleep(25);
    }
    console.log("Web: sandboxed Node, isolated environment, MCP calls, cancellation and cleanup passed");
  } finally { controller.abort(); await rm(directory,{recursive:true,force:true}); }
}

if (import.meta.main) await exerciseWebWorker(process.execPath,resolve("pi/web-client.mjs"),resolve("pi/web-access.sb"));
