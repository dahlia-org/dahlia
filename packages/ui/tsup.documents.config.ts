import { defineConfig } from "tsup";

export default defineConfig({
  entry: {
    "document-core": "src/documents/native-core.ts",
    "document-editor": "src/documents/native-editor.ts",
    "transcript-surface": "src/content-surface/transcript.ts",
    "canvas-surface": "src/content-surface/canvas.ts",
    "canvas-icons": "src/content-surface/canvas-icons.ts",
    "slides-surface": "src/content-surface/slides.ts",
    "slides-check": "src/content-surface/slides-check.ts",
    "chat-surface": "src/content-surface/chat.ts",
  },
  globalName: "DahliaDocuments", format: "iife", platform: "browser", target: "es2022",
  outDir: "dist/documents", noExternal: [/.*/], minify: true, metafile: true, sourcemap: false, clean: true,
});
