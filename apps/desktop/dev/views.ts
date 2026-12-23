import { cpSync, existsSync } from "node:fs";
import { join, sep } from "node:path";

export type Revision = { code: number; styles: string[]; restart: number };

export function copyViews(source: string, destination: string, reload: boolean) {
  const canvas = join(source, "canvas");
  const assets = join(source, "assets") + sep;
  cpSync(source, destination, {
    recursive: true,
    force: true,
    filter: (path, target) => (reload || path !== canvas) && (!path.startsWith(assets) || !existsSync(target)),
  });
}
