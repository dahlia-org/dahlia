import { realpath } from "node:fs/promises";
import { delimiter, join, resolve, sep } from "node:path";

type Selection = {action: "select" | "checkWrite"; root: string};
type DocumentRequest = {root: string; relative: string; identity: string} & (
  | {action: "list" | "read" | "prepare"}
  | {action: "create" | "replace"; version: string; body: string}
);
type Reply = {identity: string; directory: boolean; version?: string; body?: string; entries?: string[]; more?: boolean};
export type FileOperation = (request: Selection | DocumentRequest, signal?: AbortSignal) => Promise<Reply>;

function overlaps(left: string, right: string) {
  return left === right || left.startsWith(right + sep) || right.startsWith(left + sep);
}

async function checkWrite(path: string, home: string) {
  const commands = (process.env.PATH ?? "").split(delimiter).filter(Boolean);
  const startup = [process.env.BASH_ENV, process.env.ENV].filter((value): value is string => !!value);
  if (startup.some(value => /[$`]|^~[^/]/.test(value))) throw new Error();
  const sources = [home, process.env.ZDOTDIR || home].flatMap(folder =>
    [".zprofile", ".zshrc", ".zshenv", ".zlogin", ".zlogout", ".profile", ".bashrc", ".bash_profile", ".bash_login", ".bash_logout", ".cshrc", ".tcshrc", ".login", ".logout"].map(name => join(folder, name)));
  sources.push(join(process.env.XDG_CONFIG_HOME || join(home, ".config"), "fish", "config.fish"));
  const protectedPaths = await Promise.all([...commands, ...startup, ...sources].map(async value => {
    const absolute = resolve(value.replace(/^~\//, home + "/"));
    return realpath(absolute).catch(() => absolute);
  }));
  if (protectedPaths.some(item => overlaps(path.normalize().toLowerCase(), item.normalize().toLowerCase()))) throw new Error();
}

export function nativeChatFiles(helper: string, home: string): FileOperation {
  return async (request, signal) => {
    try {
      if (request.action === "checkWrite" || request.action === "prepare" || request.action === "create" || request.action === "replace") {
        await checkWrite(request.root, home);
      }
      signal?.throwIfAborted();
      const child = Bun.spawn([helper, "chat-file"], {
        stdin: Buffer.from(JSON.stringify({...request, home})), stdout: "pipe", stderr: "ignore", timeout: 15_000, signal,
      });
      const [status, result] = await Promise.all([child.exited, new Response(child.stdout).text()]);
      if (status !== 0) throw new Error();
      const reply: Reply = JSON.parse(result);
      if (!reply.identity || typeof reply.directory !== "boolean") throw new Error();
      return reply;
    } catch {
      signal?.throwIfAborted();
      if (request.action === "checkWrite") throw new Error("この場所には保存できません。保護されていない、書き込み可能な場所を選んでください。");
      throw new Error("ファイルの場所、種類、アクセス権を確認してください。");
    }
  };
}
