import { defineConfig } from "vite";
import tailwindcss from "@tailwindcss/vite";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { mascots } from "./src/contract/agent-avatar.ts";

const assets = join(import.meta.dirname, "../../packages/ui/Resources/Documents");

export default defineConfig({
  root: "src/renderer",
  base: "./",
  plugins: [tailwindcss(), {
    name: "dahlia-agent-mascots",
    generateBundle() {
      for (const file of [...mascots.map(id=>`AgentMascot${id}.webp`),"AgentMascots-LICENSE.txt"]) {
        const path = join(import.meta.dirname,"../../packages/ui/Resources/AgentMascots",file);
        this.addWatchFile(path);
        this.emitFile({type:"asset",fileName:`mascots/${file}`,source:readFileSync(path)});
      }
    },
  }, {
    name: "dahlia-canvas",
    generateBundle() {
      const files = ["canvas-surface.global.js", "canvas-icons.json", "viewer.css", "DOCUMENT-LICENSES.txt", "FONT-LICENSES.txt",
        ...readdirSync(assets).filter(file => file.endsWith(".woff2"))];
      for (const file of [...files, "canvas-surface.html"]) {
        const path = file.endsWith(".html") ? join(import.meta.dirname, "src/renderer", file) : join(assets, file);
        this.addWatchFile(path);
        this.emitFile({type:"asset", fileName:`canvas/${file}`, source:readFileSync(path)});
      }
    },
  }],
  resolve: { dedupe: ["react", "react-dom", "radix-ui", "class-variance-authority", "clsx", "tailwind-merge"] },
  build: {
    outDir: "../../.view", emptyOutDir: true,
    rolldownOptions: {
      input: ["index.html", "panel.html", "canvas.html", "agent.html", "chat.html"].map(file => join(import.meta.dirname,"src/renderer",file)),
      onLog(level, log, report) {
        // Every Radix component runs in the local WebView.
        if (log.code === "MODULE_LEVEL_DIRECTIVE" && log.message.includes("use client")) return;
        report(level, log);
      },
    },
  },
});
