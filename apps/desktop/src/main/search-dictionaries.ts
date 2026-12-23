import type { Handlers } from "../contract/request";
import type { DictionaryRequests, DictionaryTask } from "../contract/search-dictionary";
import type { SearchDictionaries } from "../platform/search-dictionaries";
import type { SearchIndex } from "../storage/search-index";

type Change = DictionaryRequests["changeSearchDictionary"]["params"];
type Dependencies = {
  index: SearchIndex;
  files: SearchDictionaries;
  choose: () => Promise<string | undefined>;
  show: (path: string) => void;
  changed: () => void;
};

export function dictionaryRequests({index, files, choose, show, changed}: Dependencies) {
  let task: DictionaryTask | undefined;
  let controller: AbortController | undefined;
  let cached = true;
  let stopped = false;
  index.start(files.open);

  const progress = () => ({...index.progress(), task: task && {...task}});
  const revision = (user: string) => `${index.preferred() ?? ""}:${user}`;

  async function execute(input: Change, current: DictionaryTask, signal: AbortSignal): Promise<DictionaryTask["state"]> {
    const draft = await files.user.read();
    signal.throwIfAborted();
    if (input.revision !== revision(draft.revision)) return "changed";
    const selection = {system: index.preferred(), user: draft.user};
    switch (input.operation) {
      case "rebuild": {
        if (draft.invalid) return "invalid";
        await index.rebuild(selection, signal);
        changed();
        return "done";
      }
      case "select": {
        const {system} = input;
        if (system !== null && typeof system !== "string") return "failed";
        if (system !== null) await files.install(system, signal, (received, total) => {
          current.received = received;
          current.total = total;
        });
        await files.validate({...selection, system}, signal);
        if (input.revision !== revision(await files.user.revision())) return "changed";
        signal.throwIfAborted();
        index.select(system);
        return "done";
      }
      case "import":
      case "clear": {
        const source = input.operation === "import" ? await choose() : undefined;
        if (input.operation === "import" && !source) return "cancelled";
        signal.throwIfAborted();
        const replacement = await files.user.replacement(source).catch(() => null);
        if (!replacement) return "invalid";
        if (replacement.user) {
          try { await files.validate({...selection, user: replacement.user}, signal); }
          catch { return signal.aborted ? "cancelled" : "invalid"; }
        }
        if (input.revision !== revision(await files.user.revision())) return "changed";
        signal.throwIfAborted();
        await replacement.save();
        return "done";
      }
    }
  }

  const handlers: Handlers<DictionaryRequests> = {
    async refreshSearchCatalog() {
      cached = !await files.catalog.refresh();
      return {releases: await files.catalog.options(), cached};
    },
    async searchDictionaries() {
      const {entries, user, invalid, revision: source} = await files.user.read();
      const releases = await files.catalog.options();
      if (stopped) throw new Error("検索辞書を読み込めませんでした。");
      return {active: index.selection(), selected: {system: index.preferred(), user}, entries, invalid,
        releases, cached, progress: progress(), revision: revision(source)};
    },
    searchIndexProgress: progress,
    changeSearchDictionary(input) {
      const {operation, run} = input;
      if (stopped || controller || !["import", "clear", "rebuild", "select"].includes(operation) ||
          typeof run !== "string" || !run || run.length > 100) throw new Error("検索辞書を変更できませんでした。");
      const current: DictionaryTask = {operation, run, state: "running"};
      task = current;
      controller = new AbortController();
      const {signal} = controller;
      void execute(input, current, signal).then(state => { current.state = state; }, () => {
        current.state = signal.aborted ? "cancelled" : "failed";
      }).finally(() => { controller = undefined; });
    },
    cancelSearchDictionary({run}) { if (run === task?.run) controller?.abort(); },
    async showSearchDictionary() {
      await files.user.prepare();
      show(files.user.path);
    },
  };
  return {handlers, close() { stopped = true; controller?.abort(); index.close(); }};
}
