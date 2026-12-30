import type { ElectrobunConfig } from "electrobun";
import { relative } from "node:path";
import { appScheme } from "./src/contract/app-link";

const session = process.env.DAHLIA_DEV_SESSION;
const output = session && relative(import.meta.dir, session);
if (session && (!output || !/^\.build\/dev-[\w-]+$/.test(output))) throw new Error("Invalid development session directory");

export default {
  app: { name: "Dahlia Bun", identifier: "local.dahlia.electrobun", version: "0.1.0", urlSchemes:[appScheme] },
  build: {
    bunVersion: "1.4.5",
    buildFolder: output ? `${output}/bundle` : "build",
    bun: { entrypoint: output ? "dev/index.ts" : "src/main/index.ts" },
    copy: { [output ? `${output}/views` : ".view"]: "views/main" },
  },
  scripts: { postBuild: "bundle.ts" },
} satisfies ElectrobunConfig;
