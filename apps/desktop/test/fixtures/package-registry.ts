import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

type Package = {name:string; version:string};

export function packageRegistry(root:string, release:Package, files:Record<string,string>, packaged:Package=release) {
  const manifest = {...release,scripts:{postinstall:"exit 1"}};
  const contents = {...files,"package.json":JSON.stringify({...manifest,...packaged})};
  for (const [name,body] of Object.entries(contents)) {
    const path = join(root,"package",name);
    mkdirSync(dirname(path),{recursive:true});
    writeFileSync(path,body);
  }
  const archive = Bun.spawnSync(["/usr/bin/tar","-czf","-","-C",root,"package"]);
  if (archive.exitCode !== 0) throw new Error("Cannot create test package");
  const paths:string[] = [];
  const {name,version} = release;
  const server = Bun.serve({hostname:"127.0.0.1",port:0,fetch(input) {
    const {pathname,origin} = new URL(input.url);
    paths.push(pathname);
    if (pathname === "/proxy/example.tgz") return new Response(new Uint8Array(archive.stdout));
    if (pathname !== `/proxy/${name}`) return new Response(null,{status:404});
    const dist = {tarball:`${origin}/proxy/example.tgz`, integrity:"sha512-"+Bun.CryptoHasher.hash("sha512",archive.stdout,"base64")};
    return Response.json({name,"dist-tags":{latest:version},versions:{[version]:{...manifest,dist}}});
  }});
  return {paths,url:()=>`${server.url}proxy/`,[Symbol.dispose]() { server.stop(true); }};
}
