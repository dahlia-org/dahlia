import { dirname, join } from "node:path";
import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";

export function dataFolder(profile?: string) {
  if (profile === undefined) return "Library/Application Support/Dahlia Bun";
  if (!/^[a-f0-9]{16}$/.test(profile)) throw new Error("Invalid development profile");
  // Keep the MCP socket path within the existing macOS byte budget.
  return `Library/DahliaDev/${profile}`;
}

// Keep the startup lock outside the directory that reset moves.
export function withDataDirectory<T>(home: string, operation: (root: string) => T, profile?: string): T {
  const root = join(home, dataFolder(profile));
  mkdirSync(dirname(root), { recursive:true, mode:0o700 });
  const lock = new Database(root + ".lock.sqlite");
  try {
    lock.exec("BEGIN EXCLUSIVE");
    return operation(root);
  } finally {
    lock.close();
  }
}
