import { expect, test } from "bun:test";
import type { UpdateStatus } from "../src/contract/updates";
import { applicationMenu, applicationMenuItems, updateMenuItem } from "../src/main/application-menu";
import { shellLanguage } from "../src/main/shell-language";

function fixture() {
  const shell = shellLanguage("ja");
  const updates: {status: UpdateStatus} = {status:"unavailable"};
  const installed: ReturnType<typeof applicationMenuItems>[] = [];
  const calls: string[] = [];
  const actions = {
    show: () => { calls.push("show"); },
    meeting: () => { calls.push("meeting"); },
    chat: () => { calls.push("chat"); },
    quit: () => { calls.push("quit"); },
    settings: async (page: string) => { calls.push(page); return true; },
    update: async () => { calls.push("update"); },
    notify: (message: string) => { calls.push(message); },
  };
  const menu = applicationMenu(shell, updates, actions, items => installed.push(items));
  return {shell, updates, installed, calls, actions, ...menu};
}

test("app commands keep distinct shortcuts, use native editing and route quit through the recording lifecycle", () => {
  const {refresh, installed, shell, updates} = fixture();
  refresh();
  refresh();
  expect(installed).toHaveLength(1);
  expect(installed[0].map(group => group.label)).toEqual(["Dahlia Bun", "ファイル", "編集", "ウィンドウ", "ヘルプ"]);
  const entries = installed[0].flatMap(group => [...group.submenu]);
  expect(entries).not.toContainEqual(expect.objectContaining({action:"panel"}));
  const shortcuts = entries.flatMap(item => "accelerator" in item && item.accelerator ? [item.accelerator] : []);
  expect(new Set(shortcuts).size).toBe(shortcuts.length);
  expect(entries).toContainEqual({label:"新規ミーティング", action:"meeting", accelerator:"Cmd+N"});
  expect(entries).toContainEqual({label:"新しい会話", action:"chat", accelerator:"Cmd+Shift+N"});
  expect(entries).toContainEqual({label:"設定…", action:"settings", accelerator:"Cmd+,"});
  expect(entries).toContainEqual({label:"Dahlia Bun を終了", action:"quit", accelerator:"Cmd+Q"});
  expect(entries).toContainEqual({label:"取り消す", role:"undo", accelerator:"Cmd+Z"});
  expect(entries.some(item => "action" in item && item.action === "update")).toBeFalse();
  shell.setChoice("en");
  refresh();
  expect(installed[1].map(group => group.label)).toEqual(["Dahlia Bun", "File", "Edit", "Window", "Help"]);
  expect(installed[1][1].submenu).toContainEqual({label:"New Chat", action:"chat", accelerator:"Cmd+Shift+N"});
  for (const status of ["idle", "available", "ready", "restarting"] as const) {
    updates.status = status;
    refresh();
    expect(installed.at(-1)![0].submenu).toContainEqual(updateMenuItem(status, shell.text)!);
  }
  expect(installed).toHaveLength(6);
  expect(updateMenuItem("ready", shell.text)?.label).toBe("Restart to update");
  expect(updateMenuItem("restarting", shell.text)?.enabled).toBeFalse();
});

test("menu routes only recognized actions and keeps quit available while restarting", async () => {
  const {select, updates, calls} = fixture();
  for (const action of ["show", "panel", "meeting", "chat", "settings", "diagnostics", "update", "other"]) await select(action);
  expect(calls).toEqual(["show", "meeting", "chat", "general", "diagnostics"]);
  calls.length = 0;
  updates.status = "available";
  await select("update");
  updates.status = "restarting";
  for (const action of ["show", "panel", "meeting", "chat", "diagnostics", "settings", "update", "quit"]) await select(action);
  expect(calls).toEqual(["update", "quit"]);
});

test("an unavailable chat window reports a failed meeting command without exposing the RPC error",async()=>{
  const {select,actions,calls}=fixture();
  actions.meeting=async()=>{throw Error("private detail");};
  await select("meeting");
  expect(calls).toEqual(["操作できませんでした。もう一度お試しください。"]);
});

test("blocked settings and update failures have distinct localized guidance without raw errors", async () => {
  const {select, updates, calls, shell, actions} = fixture();
  actions.settings = async () => false;
  actions.update = async () => { throw new Error("private detail"); };
  await select("diagnostics");
  shell.setChoice("en");
  updates.status = "idle";
  await select("update");
  updates.status = "ready";
  await select("update");
  expect(calls).toEqual(["ダイアログを閉じてから再度お試しください。", "Couldn’t check for updates.",
    "Finish pending work and edits, then close any dialogs before restarting."]);
});
