import { defineConfig } from "vite";
import tailwindcss from "@tailwindcss/vite";

export default defineConfig({
  root: "src/renderer",
  base: "./",
  plugins: [tailwindcss()],
  resolve: { dedupe: ["react", "react-dom", "radix-ui", "class-variance-authority", "clsx", "tailwind-merge"] },
  build: {
    outDir: "../../.view", emptyOutDir: true,
    rolldownOptions: {
      onLog(level, log, report) {
        // Every Radix component runs in the local WebView.
        if (log.code === "MODULE_LEVEL_DIRECTIVE" && log.message.includes("use client")) return;
        report(level, log);
      },
    },
  },
});
