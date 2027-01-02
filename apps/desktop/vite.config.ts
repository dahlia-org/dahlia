import solid from "@solidjs/vite-plugin";
import { defineConfig } from "vite";
import tailwindcss from "@tailwindcss/vite";
import { readFileSync, readdirSync } from "node:fs";
import { createRequire } from "node:module";
import { basename, dirname, join } from "node:path";
import { mascots } from "./src/contract/agent-avatar.ts";

const kumu = dirname(createRequire(import.meta.url).resolve("@mats16/kumu/package.json"));
const mermaid = dirname(createRequire(import.meta.url).resolve("mermaid/package.json"));
const assets = join(import.meta.dirname, "assets/Documents");

// Lucide's "solid" export ships JSX source alongside the application's Solid entries.
export const solidViews = () => solid({include:[/\.tsx$/, /\/@lucide\/solid\/dist\/source\/.*\.jsx$/]});

export default defineConfig({
  root: "src/renderer",
  base: "./",
  plugins: [solidViews(), tailwindcss(), {
    name: "dahlia-mermaid-notices",
    generateBundle() {
      for (const file of ["LICENSE","THIRD_PARTY_NOTICES"]) {
        this.emitFile({type:"asset",fileName:`mermaid/${file}`,source:readFileSync(join(mermaid,file))});
      }
    },
  }, {
    name: "dahlia-agent-mascots",
    generateBundle() {
      for (const file of [...mascots.map(id=>`AgentMascot${id}.webp`),"AgentMascots-LICENSE.txt"]) {
        const path = join(import.meta.dirname,"assets/AgentMascots",file);
        this.addWatchFile(path);
        this.emitFile({type:"asset",fileName:`mascots/${file}`,source:readFileSync(path)});
      }
    },
  }, {
    name: "dahlia-canvas",
    buildStart() {
      this.emitFile({type:"chunk", id:join(import.meta.dirname, "lib/content-surface/canvas.ts"), fileName:"canvas/canvas-surface.js"});
    },
    generateBundle() {
      const files = ["canvas-icons.json", "DOCUMENT-LICENSES.txt", "FONT-LICENSES.txt",
        ...readdirSync(assets).filter(file => file.endsWith(".woff2"))];
      const paths = [
        ...files.map(file => join(assets, file)),
        join(import.meta.dirname, "src/renderer/canvas-surface.html"),
        ...["viewer.css", "LICENSE", "THIRD_PARTY_LICENSES.md"].map(file => join(kumu, file)),
      ];
      for (const path of paths) {
        this.addWatchFile(path);
        this.emitFile({type:"asset", fileName:`canvas/${basename(path)}`, source:readFileSync(path)});
      }
    },
  }],
  resolve: { dedupe: ["solid-js", "@solidjs/web"] },
  build: {
    outDir: "../../.view", emptyOutDir: true,
    license: {fileName:"THIRD-PARTY-LICENSES.md"},
    rolldownOptions: {
      input: ["index.html", "canvas.html", "agent.html", "chat.html"].map(file => join(import.meta.dirname,"src/renderer",file)),
    },
  },
});
