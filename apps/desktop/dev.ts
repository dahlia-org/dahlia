import { Database } from "bun:sqlite";
import { existsSync, lstatSync, renameSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { withDataDirectory } from "./src/storage/directory";
import { databaseName } from "./src/storage/store";

export function resetDevelopmentData(home: string) {
  return withDataDirectory(home, archive);
}

function archive(root: string) {
  if (!existsSync(root)) return;
  if (!lstatSync(root).isDirectory()) throw new Error("Invalid development data directory");
  const file = join(root, databaseName);
  if (existsSync(file)) {
    const db = new Database(file, { readwrite: true });
    try {
      db.exec("BEGIN EXCLUSIVE; ROLLBACK;");
    } catch (cause) {
      throw new Error("Cannot reset the database. Close Dahlia Bun before retrying.", { cause });
    } finally {
      db.close();
    }
  }
  const backup = root + ".backup-" + crypto.randomUUID();
  renameSync(root, backup);
  return backup;
}

if (import.meta.main) {
  const args = Bun.argv.slice(2);
  if (args.length && (args.length !== 1 || args[0] !== "--reset-db")) {
    throw new Error("Usage: bun run dev [--reset-db]");
  }
  if (args.length) {
    const backup = resetDevelopmentData(homedir());
    if (backup) console.log("Previous development data saved in", backup);
  }
  const { develop } = await import("./dev/watch");
  await develop();
}
