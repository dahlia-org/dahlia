import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

// Keep the startup lock outside the directory that reset moves.
export function withDataDirectory<T>(home: string, operation: (root: string) => T): T {
  const parent = join(home, "Library/Application Support");
  mkdirSync(parent, { recursive:true, mode:0o700 });
  const root = join(parent, "Dahlia Bun");
  const lock = new Database(root + ".lock.sqlite");
  try {
    lock.exec("BEGIN EXCLUSIVE");
    return operation(root);
  } finally {
    lock.close();
  }
}
