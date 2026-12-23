import { fileLocationLimit, locationAlias, type ChatFileRequests, type FileLocation } from "../contract/chat-files";
import type { Handlers } from "../contract/request";
import type { FileOperation } from "../platform/chat-files";
import type { FileGrant } from "../storage/chat-file-grants";

type Options = {
  storage: {read(): FileGrant[]; save(grants: FileGrant[]): void};
  choose(working: boolean): Promise<string | undefined>;
  perform: FileOperation;
};

function location({id, path, directory, working, permission}: FileGrant): FileLocation {
  return {id, path, directory, working, permission};
}

export function chatFileAccess({storage, choose, perform}: Options) {
  let grants = storage.read();
  let revision = new AbortController();
  const locations = () => grants.map(location);

  function commit(next: FileGrant[]) {
    storage.save(next);
    grants = next;
    const previous = revision;
    revision = new AbortController();
    previous.abort();
    return locations();
  }

  const handlers: Handlers<ChatFileRequests> = {
    chatFileLocations: locations,
    async chooseChatLocation({working}) {
      if (typeof working !== "boolean") throw new Error("ファイルの場所を確認してください。");
      const current = revision;
      const path = await choose(working);
      if (!path) return locations();
      const {identity, directory} = await perform({action: "select", root: path});
      if (current !== revision || working && !directory) throw new Error("ファイルの場所を確認してください。");
      const remaining = grants.filter(grant => !working || !grant.working);
      if (remaining.length >= fileLocationLimit) throw new Error("許可する場所は16件までです。");
      const id = crypto.randomUUID();
      const added: FileGrant = {id, path, working, directory, identity, permission: "read"};
      if (remaining.some(grant => grant.identity === identity || grant.path === path || locationAlias(grant) === locationAlias(added))) {
        throw new Error("この場所はすでに登録されています。");
      }
      return commit(working ? [added, ...remaining] : [...remaining, added]);
    },
    async changeChatLocation({id, permission}) {
      const current = revision;
      const selected = grants.find(grant => grant.id === id);
      if (!selected || !["read", "write", "remove"].includes(permission)) throw new Error("ファイルの場所を確認してください。");
      if (permission === "remove") return commit(grants.filter(grant => grant !== selected));
      if (permission === "write") {
        const pin = await perform({action: "checkWrite", root: selected.path});
        if (current !== revision || pin.identity !== selected.identity || pin.directory !== selected.directory) {
          throw new Error("場所が変わりました。選び直してください。");
        }
      }
      return commit(grants.map(grant => grant === selected ? {...grant, permission} : grant));
    },
  };

  function session() {
    if (!grants.length) return;
    const {signal} = revision;
    const allowed = locations();
    return {allowed, signal, async run(id: string, relative: string, input:
      {action: "list" | "read" | "prepare"} | {action: "replace" | "create"; body: string; version: string}, stop: AbortSignal) {
      const grant = grants.find(item => item.id === id);
      if (!grant || signal.aborted || stop.aborted || !grant.directory && relative ||
          input.action !== "list" && input.action !== "read" && grant.permission !== "write") throw new Error("File access unavailable");
      const reply = await perform({...input, root: grant.path, identity: grant.identity, relative}, AbortSignal.any([stop, signal]));
      if (input.action === "replace" && !grant.directory && !signal.aborted) {
        const next = grants.map(item => item === grant ? {...grant, identity: reply.identity} : item);
        storage.save(next);
        grants = next;
      }
      return reply;
    }};
  }
  function summary() {
    return {workingDirectory:grants.some(grant=>grant.working),additional:grants.filter(grant=>!grant.working).length};
  }

  return {handlers, session, summary};
}

export type ChatFileSession = NonNullable<ReturnType<ReturnType<typeof chatFileAccess>["session"]>>;
