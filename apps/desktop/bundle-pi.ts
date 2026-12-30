import { $ } from "bun";
import { join } from "node:path";

export async function bundlePi(outdir:string) {
  await $`bun install --frozen-lockfile --ignore-scripts`.cwd("pi");
  const modules="pi/node_modules";
  const bundle=await Bun.build({
    entrypoints:["pi/worker.mjs","pi/web-client.mjs",join(modules,"@earendil-works/pi-coding-agent/dist/utils/image-resize-worker.js")],
    target:"bun",metafile:true,minify:true,naming:"[name].js",outdir,
  });
  if (!bundle.success || !bundle.metafile) throw new AggregateError(bundle.logs,"Cannot bundle the Pi SDK");
  await Bun.write(join(outdir,"THIRD-PARTY-NOTICES.txt"),await notices(Object.keys(bundle.metafile.inputs)));
  await $`cp pi/web-access.sb pi/oauth-callback.html ${modules}/@silvia-odwyer/photon-node/photon_rs_bg.wasm ${outdir}/`;
  await $`cp -R pi/pi-auto-review ${outdir}/`;
}

async function notices(inputs:string[]) {
  const packages=new Set(inputs.flatMap(file=>file.match(/^.*node_modules\/(?:@[^/]+\/)?[^/]+/)?.[0] ?? []));
  const sections=[];
  for (const dir of [...packages].sort()) {
    const {name,version,license,author}=await Bun.file(join(dir,"package.json")).json();
    const files=Array.from(new Bun.Glob("*").scanSync({cwd:dir})).filter(file=>/^(licen[cs]e|notice)(\.|$)/i.test(file));
    const texts=await Promise.all(files.map(file=>Bun.file(join(dir,file)).text()));
    if (!texts.length && license==="MIT") {
      const template=await Bun.file("pi/pi-auto-review/LICENSE").text();
      texts.push(template.replace(/^Copyright .*$/m,"Author: "+(author.name ?? author)));
    }
    if (!texts.length && license==="Apache-2.0") texts.push(await Bun.file("pi/node_modules/@aws-sdk/client-bedrock-runtime/LICENSE").text());
    if (!texts.length) throw new Error("Missing license for "+name);
    sections.push([name+" "+version,...texts].join("\n"));
  }
  return sections.join("\n\n");
}
