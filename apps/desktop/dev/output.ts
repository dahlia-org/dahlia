import { closeSync, openSync, readSync, watch } from "node:fs";

export function followOutput(path: string, write: (chunk: Buffer) => void) {
  const file = openSync(path, "w+");
  const buffer = Buffer.allocUnsafe(64 * 1024);
  function drain() {
    for (;;) {
      const count = readSync(file, buffer);
      if (!count) return;
      write(Buffer.from(buffer.subarray(0, count)));
    }
  }
  const watcher = watch(path, drain);
  return {
    path,
    [Symbol.dispose]() {
      watcher.close();
      // open -W can return before the last file change notification.
      try { drain(); } finally { closeSync(file); }
    },
  };
}
