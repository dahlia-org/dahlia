import type { UpdateStatus } from "../contract/updates";
import type { ShellLanguage } from "./shell-language";

type Actions = {
  show: () => void;
  panel: () => void;
  meeting: () => void;
  chat: () => void;
  settings: (page: "general" | "diagnostics") => Promise<boolean>;
  update: () => Promise<void>;
  quit: () => void;
  notify: (message: string) => void;
};

export function updateMenuItem(status: UpdateStatus, text: ShellLanguage["text"]) {
  if (status === "unavailable") return;
  const label = status === "ready" ? "再起動して更新" : status === "available" ? "アップデートがあります…" : "アップデートを確認…";
  return {type:"normal", label:text(label), action:"update", enabled:status !== "restarting"} as const;
}

export function applicationMenuItems(status: UpdateStatus, text: ShellLanguage["text"]) {
  const divider = {type:"divider"} as const;
  const update = updateMenuItem(status, text);
  return [
    {label:"Dahlia Bun", submenu:[
      {label:text("Dahlia Bun について"), role:"about"},
      ...(update ? [update] : []),
      divider,
      {label:text("設定…"), action:"settings", accelerator:"Cmd+,"},
      divider,
      {label:text("Dahlia Bun を非表示"), role:"hide", accelerator:"Cmd+H"},
      {label:text("ほかを非表示"), role:"hideOthers", accelerator:"Cmd+Alt+H"},
      {label:text("すべてを表示"), role:"showAll"},
      divider,
      {label:text("Dahlia Bun を終了"), action:"quit", accelerator:"Cmd+Q"},
    ]},
    {label:text("ファイル"), submenu:[
      {label:text("新規ミーティング"), action:"meeting", accelerator:"Cmd+N"},
      {label:text("新しい会話"), action:"chat", accelerator:"Cmd+Shift+N"},
      divider,
      {label:text("ウィンドウを閉じる"), role:"close", accelerator:"Cmd+W"},
    ]},
    {label:text("編集"), submenu:[
      {label:text("取り消す"), role:"undo", accelerator:"Cmd+Z"},
      {label:text("やり直す"), role:"redo", accelerator:"Cmd+Shift+Z"},
      divider,
      {label:text("カット"), role:"cut", accelerator:"Cmd+X"},
      {label:text("コピー"), role:"copy", accelerator:"Cmd+C"},
      {label:text("ペースト"), role:"paste", accelerator:"Cmd+V"},
      {label:text("ペーストしてスタイルを合わせる"), role:"pasteAndMatchStyle", accelerator:"Cmd+Shift+Alt+V"},
      {label:text("すべてを選択"), role:"selectAll", accelerator:"Cmd+A"},
    ]},
    {label:text("ウィンドウ"), submenu:[
      {label:text("しまう"), role:"minimize", accelerator:"Cmd+M"},
      {label:text("拡大／縮小"), role:"zoom"},
      divider,
      {label:text("Dahlia Bun を表示"), action:"show"},
      {label:text("録音パネルを表示"), action:"panel"},
    ]},
    {label:text("ヘルプ"), submenu:[{label:text("診断…"), action:"diagnostics"}]},
  ];
}

export function applicationMenu(shell: ShellLanguage, updates: {status: UpdateStatus}, actions: Actions,
  install: (menu: ReturnType<typeof applicationMenuItems>) => void) {
  let previous: string | undefined;
  function refresh() {
    const key = `${shell.language()}:${updates.status}`;
    if (previous === key) return;
    install(applicationMenuItems(updates.status, shell.text));
    previous = key;
  }
  async function select(action: string) {
    try {
      if (action === "quit") return actions.quit();
      if (updates.status === "restarting") return;
      switch (action) {
        case "show": return actions.show();
        case "panel": return actions.panel();
        case "meeting": return actions.meeting();
        case "chat": return actions.chat();
        case "settings":
        case "diagnostics":
          if (!await actions.settings(action === "settings" ? "general" : "diagnostics")) {
            actions.notify(shell.text("ダイアログを閉じてから再度お試しください。"));
          }
          return;
        case "update":
          if (updates.status !== "unavailable") await actions.update();
          return;
      }
    } catch {
      if (action === "update" && updates.status === "ready") {
        actions.notify(shell.text("処理と編集を完了し、ダイアログを閉じてから再起動してください。"));
      } else {
        actions.notify(shell.text(action === "update" ? "アップデートを確認できませんでした。" : "操作できませんでした。もう一度お試しください。"));
      }
    }
  }
  return {refresh, select};
}
