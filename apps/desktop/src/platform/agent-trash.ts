import { basename, dirname } from "node:path";

export function trashAgentHome(helper: string, path: string, device: bigint, inode: bigint): string {
  const payload = `{"id":${JSON.stringify(basename(path))},"device":${device},"inode":${inode}}`;
  const result = Bun.spawnSync([helper, "trash-agent-home"], {cwd: dirname(path), stdin: Buffer.from(payload), stderr: "pipe"});
  if (result.exitCode !== 0) throw new Error("ホームフォルダをゴミ箱へ移動できませんでした。Agent は削除していません。");
  const receipt: unknown = JSON.parse(result.stdout.toString());
  if (typeof receipt !== "string" || !receipt.startsWith("/")) throw new Error("ホームフォルダの移動先を確認してください。");
  return receipt;
}
