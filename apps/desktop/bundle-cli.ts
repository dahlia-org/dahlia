import { join } from "node:path";
import { chmod } from "node:fs/promises";

export async function bundleCli(contents:string,profile?:string) {
  const release=["stable","canary"].includes(process.env.ELECTROBUN_BUILD_ENV ?? "");
  const client=process.env.DAHLIA_DATABRICKS_CLIENT_ID?.trim() || (release ? "" : "databricks-cli");
  if (release && client==="databricks-cli") throw new Error("Register a Databricks OAuth client for distribution.");
  await Bun.write(join(contents,"Resources/databricks-client.json"),JSON.stringify(client));
  const result=await Bun.build({entrypoints:[join(import.meta.dir,"src/main/dahlia.ts")],
    target:"bun",outdir:join(contents,"Resources"),minify:true});
  if (!result.success) throw new AggregateError(result.logs,"Cannot build dahlia");
  const path=join(contents,"Resources/dahlia");
  await Bun.write(path,`#!/bin/sh
set -eu
launcher=$(/usr/bin/readlink -f "$0")
cd "\${launcher%/*}"
exec ../MacOS/bun --no-install --no-env-file ./dahlia.js ${profile ? `--dev-profile ${profile} ` : ""}"$@"
`);
  await chmod(path,0o755);
}
