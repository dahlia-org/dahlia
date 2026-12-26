import { realpath } from "node:fs/promises";
import { dirname, join } from "node:path";
import { RuntimeUnavailable } from "../contract/provider";
import { homedir } from "node:os";

// Dahlia's worker imports the SDK from the installation owning the selected CLI.
export async function externalPi(binary="") {
  const command=Bun.which(binary || "pi",{PATH:[process.env.PATH,join(homedir(),".local/bin"),"/opt/homebrew/bin","/usr/local/bin"].filter(Boolean).join(":")});
  if (!command) throw new RuntimeUnavailable("Pi の実行ファイルが見つかりません。");
  try {
    const entry=await realpath(command);
    let root=dirname(entry);
    for (let depth=0;depth<4;depth++,root=dirname(root)) {
      const file=join(root,"package.json");
      if (!await Bun.file(file).exists()) continue;
      const pkg=await Bun.file(file).json();
      if (pkg.name!=="@earendil-works/pi-coding-agent") continue;
      const {version}=pkg;
      const bin=typeof pkg.bin==="string" ? pkg.bin : pkg.bin.pi;
      if (await realpath(join(root,bin))!==entry || !await Bun.file(join(root,pkg.main)).exists()) break;
      if (typeof version!=="string" || !/^\d+\.\d+\.\d+(?:[-+][\w.-]+)?$/.test(version)) break;
      async function dependency(name:string) {
        const nested=join(root,"node_modules/@earendil-works",name);
        return realpath(nested).catch(()=>realpath(join(dirname(root),name)));
      }
      const [ai,mcp]=await Promise.all([dependency("pi-ai"),dependency("pi-mcp")]);
      return {version, packages:{"pi-coding-agent":root,"pi-ai":ai,"pi-mcp":mcp}};
    }
  } catch {}
  throw new RuntimeUnavailable("Pi SDK を含む npm 版の pi 実行ファイルを指定してください。");
}
