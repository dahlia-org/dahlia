import { existsSync, readdirSync } from "node:fs";

// Either file is evidence of an expected segment, even after an interrupted rotation.
export function segmentFiles(dir: string) {
  const files = new Set(existsSync(dir) ? readdirSync(dir) : []);
  const stems = new Set<string>();
  for (const file of files) {
    const match = /^((?:mic|system)(?:-\d+)?)\.(?:caf|start)$/.exec(file);
    if (match) stems.add(match[1]!);
  }
  return {files, stems};
}
