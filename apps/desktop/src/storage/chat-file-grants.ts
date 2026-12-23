import { closeSync, constants, fstatSync, openSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileLocationLimit, type FileLocation } from "../contract/chat-files";

export type FileGrant = FileLocation & {identity: string};

function valid(grant: FileGrant) {
  return grant && typeof grant.id === "string" && /^[0-9a-f-]{36}$/.test(grant.id) &&
    typeof grant.path === "string" && grant.path.startsWith("/") && typeof grant.identity === "string" &&
    typeof grant.directory === "boolean" && typeof grant.working === "boolean" && (!grant.working || grant.directory) &&
    (grant.permission === "read" || grant.permission === "write");
}

export function chatFileGrants(root: string) {
  const path = join(root, "chat-locations.json");
  return {
    read(): FileGrant[] {
      try {
        const descriptor = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
        try {
          const status = fstatSync(descriptor);
          if (!status.isFile() || status.nlink !== 1 || (status.mode & 0o077) || status.size > 64 * 1024) return [];
          const grants: unknown = JSON.parse(readFileSync(descriptor, "utf8"));
          if (Array.isArray(grants) && grants.length <= fileLocationLimit && grants.every(valid) &&
              grants.filter(grant => grant.working).length <= 1 && new Set(grants.map(grant => grant.id)).size === grants.length) return grants;
        } finally { closeSync(descriptor); }
      } catch { return []; }
      return [];
    },
    save(grants: FileGrant[]) {
      const temporary = `${path}.${crypto.randomUUID()}`;
      try {
        writeFileSync(temporary, JSON.stringify(grants), {mode: 0o600, flag: "wx"});
        renameSync(temporary, path);
      } catch {
        try { unlinkSync(temporary); } catch {}
        throw new Error("ファイルのアクセス権を保存できませんでした。");
      }
    },
  };
}
