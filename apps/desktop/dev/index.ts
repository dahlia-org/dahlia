import { BrowserView, Utils } from "electrobun/bun";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { copyViews, type Revision } from "./views";

const session = process.env.DAHLIA_DEV_SESSION;
if (!session || !process.env.DAHLIA_DEV_PROFILE || !process.env.DAHLIA_DEV_REVISION) {
  throw new Error("Start the development app with bun run dev");
}
const { canReload } = await import("../src/main/index");
let applied = process.env.DAHLIA_DEV_REVISION!;
let updating = false;
let deferred = false;

function replaceStyles(paths: string[]) {
  for (const sheet of document.querySelectorAll<HTMLLinkElement>('link[rel="stylesheet"]')) {
    const prefix = sheet.href.split("/").pop()!.replace(/-[\w-]{8}\.css$/, "-");
    const path = paths.find(item => item.startsWith(`assets/${prefix}`));
    if (path) sheet.href = `./${path}`;
  }
}

async function update() {
  if (updating) return;
  updating = true;
  try {
    if (existsSync(`${session}/stop`)) {
      clearInterval(timer);
      Utils.quit();
      return;
    }
    const pending = readFileSync(`${session}/revision`, "utf8");
    if (pending === applied) return;
    const previous: Revision = JSON.parse(applied);
    const next: Revision = JSON.parse(pending);
    const restart = next.restart !== previous.restart;
    const reload = next.code !== previous.code;
    if ((restart || reload) && !await canReload()) {
      if (!deferred) console.log("[dev] 処理または編集の完了後に反映します。");
      deferred = true;
      return;
    }
    if (restart) {
      clearInterval(timer);
      writeFileSync(`${session}/relaunch`, "");
      console.log("[dev] Bun を再起動します。");
      Utils.quit();
      return;
    }
    copyViews(`${session}/views`, resolve("../Resources/app/views/main"), reload);
    for (const view of BrowserView.getAll()) {
      view.executeJavascript(reload ? "location.reload()" : `(${replaceStyles.toString()})(${JSON.stringify(next.styles)})`);
    }
    applied = pending;
    deferred = false;
    console.log(reload ? "[dev] 画面を再読み込みしました。" : "[dev] スタイルを更新しました。");
  } catch (error) {
    if (!deferred) console.warn("[dev] 更新を再試行します。", error);
    deferred = true;
  } finally {
    updating = false;
  }
}

const timer = setInterval(update, 400);
