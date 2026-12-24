import { existsSync, mkdtempSync, renameSync, rmSync, watch, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { build } from "vite";
import type { Revision } from "./views";

import { dataFolder } from "../src/storage/directory";

export async function develop(profile: string) {
  const session = mkdtempSync(resolve(".build/dev-"));
  const revision: Revision = { code: 0, styles: [], restart: 0 };
  let changedCode = true;
  let child: Bun.Subprocess | undefined;
  let stopping = false;
  let debounce: ReturnType<typeof setTimeout> | undefined;
  let viewsReady = false;
  const done = Promise.withResolvers<void>();
  function publish() {
    if (stopping || !viewsReady) return;
    writeFileSync(`${session}/next`, JSON.stringify(revision));
    renameSync(`${session}/next`, `${session}/revision`);
    launch();
  }
  const sources = ["src/main", "src/platform", "src/storage", "src/contract", "pi", "../../packages/pi-shared", "../../packages/ui/src/content-surface"];
  const watchers = sources.map(source => watch(source, { recursive: true }, (_, file) => {
    if (!file || file.includes("node_modules/") || !/\.(ts|m|mjs|json|html|lock|md|sb)$/.test(file)) return;
    clearTimeout(debounce);
    debounce = setTimeout(() => {
      revision.restart++;
      publish();
    }, 200);
  }));
  const views = await build({ mode: "watch", define: { "import.meta.env.DAHLIA_DATA_FOLDER": JSON.stringify(dataFolder(profile)) }, logLevel: "error", clearScreen: false, build: { outDir: `${session}/views`, watch: {} }, plugins: [{
    name: "dahlia-live-views",
    buildStart() {
      viewsReady = false;
    },
    watchChange(path) {
      if (!path.endsWith(".css") || path.endsWith("/viewer.css")) changedCode = true;
    },
    writeBundle(_, bundle) {
      if (changedCode) revision.code++;
      changedCode = false;
      revision.styles = Object.keys(bundle).filter(path => path.startsWith("assets/") && path.endsWith(".css"));
      viewsReady = true;
      publish();
    },
  }] });
  if (!("close" in views)) throw new Error("Vite did not start in watch mode");
  function launch() {
    if (stopping || child || !viewsReady) return;
    console.log("[dev] Dahlia を起動します。UI・Bun の変更を監視中です。");
    const starting = revision.restart;
    // LaunchServices makes Dahlia responsible for TCC requests from its native helper.
    child = Bun.spawn(["bun", "dev/launch.ts"], {
      detached: true, // Keep open -W alive until the app consumes the stop file on Ctrl+C.
      stdio: ["inherit", "inherit", "inherit"],
      env: { ...process.env, DAHLIA_DEV_PROFILE: profile, DAHLIA_DEV_SESSION: session, DAHLIA_DEV_REVISION: JSON.stringify(revision) },
    });
    void child.exited.then(code => {
      child = undefined;
      if (stopping) return;
      if (existsSync(`${session}/relaunch`)) {
        rmSync(`${session}/relaunch`);
        launch();
      } else if (!code) stop();
      else if (revision.restart !== starting) launch();
      else console.error("[dev] 起動に失敗しました。次の変更を待っています。");
    });
  }
  function stop() {
    stopping = true;
    if (child) writeFileSync(`${session}/stop`, "");
    done.resolve();
  }
  process.once("SIGINT", stop);
  process.once("SIGTERM", stop);
  try {
    await done.promise;
  } finally {
    clearTimeout(debounce);
    for (const watcher of watchers) watcher.close();
    await views.close();
    await child?.exited;
    rmSync(session, {recursive: true, force: true});
  }
}
