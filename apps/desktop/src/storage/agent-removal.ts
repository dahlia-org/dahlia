import type { Database } from "bun:sqlite";
import { lstatSync, renameSync } from "node:fs";
import { join } from "node:path";
import type { AgentRemoval } from "../contract/assistant";

export type TrashHome = (path: string, device: bigint, inode: bigint) => string;

function moveHome(root: string, id: string, trash: TrashHome) {
  const parent = join(root, "agents");
  const home = join(parent, id);
  const info = lstatSync(home, {bigint: true});
  if (!lstatSync(parent).isDirectory() || !info.isDirectory() || info.uid !== BigInt(process.getuid!())) {
    throw new Error("Bot ホームの所有者と場所を確認してください。");
  }
  const destination = trash(home, info.dev, info.ino);
  return () => {
    try {
      const moved = lstatSync(destination, {bigint: true});
      if (moved.dev !== info.dev || moved.ino !== info.ino || lstatSync(home, {throwIfNoEntry: false})) throw new Error();
      renameSync(destination, home);
    } catch { throw new Error(`ホームフォルダを復元できませんでした。ゴミ箱を確認してください: ${destination}`); }
  };
}

export function removeAgent(db: Database, root: string, workspace: string, input: AgentRemoval, trash?: TrashHome) {
  const {id, revision, trashHome} = input;
  if (!/^[a-f0-9-]{36}$/.test(id) || typeof trashHome !== "boolean" || (trashHome && !trash)) throw new Error("削除対象を確認してください。");
  let restore: (() => void) | undefined;
  try {
    db.transaction(() => {
      if (!db.query<{"1":number}, [string,string,number]>("SELECT 1 FROM agents WHERE workspace=? AND id=? AND revision=?").get(workspace, id, revision)) {
        throw new Error("Bot の設定が変更されました。開き直してください。");
      }
      if (db.query<{"1":number}, [string]>("SELECT 1 FROM tasks WHERE agent=? AND status IN ('pending','running')").get(id)) {
        throw new Error("実行中または待機中のタスクを完了するか、中止してください。");
      }
      db.run<[string]>("UPDATE messages SET pending_memory=0 WHERE thread IN (SELECT id FROM threads WHERE agent=?)", [id]);
      db.run<[string]>("UPDATE chat_attempts SET retryable=0 WHERE thread IN (SELECT id FROM threads WHERE agent=?)",[id]);
      db.run<[string,string]>("UPDATE threads SET agent=NULL,private_dialogue=0,archived=1 WHERE workspace=? AND agent=?", [workspace, id]);
      db.run<[string]>("DELETE FROM task_recordings WHERE task IN (SELECT id FROM tasks WHERE agent=?)", [id]);
      db.run<[string]>("DELETE FROM tasks WHERE agent=?", [id]);
      db.run<[string]>("DELETE FROM schedules WHERE agent=?", [id]);
      db.run<[string]>("DELETE FROM memory_checkpoints WHERE agent=?", [id]);
      db.run<[string]>("DELETE FROM agent_projections WHERE agent=?", [id]);
      db.run<[string,string]>("DELETE FROM agents WHERE workspace=? AND id=?", [workspace, id]);
      if (trashHome && trash) restore = moveHome(root, id, trash);
    })();
  } catch (error) {
    restore?.();
    throw error;
  }
}
