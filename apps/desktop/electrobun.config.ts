import type { ElectrobunConfig } from "electrobun";

export default {
  app: { name: "Dahlia Bun", identifier: "local.dahlia.electrobun", version: "0.1.0" },
  build: {
    bun: { entrypoint: "src/main/index.ts" },
    copy: { ".view": "views/main" },
  },
  scripts: { postBuild: "bundle.ts" },
} satisfies ElectrobunConfig;
