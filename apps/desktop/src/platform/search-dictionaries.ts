import { mkdtemp, open, rename, rm } from "node:fs/promises";
import { join } from "node:path";
import type { DictionarySelection, OpenAnalyzer } from "../contract/search-dictionary";
import { openSearchAnalyzer } from "./search-analyzer";
import { releaseId, SearchCatalog, supported, type DictionaryFetch, type Release } from "./search-catalog";
import { isDictionary } from "./search-files";
import { UserDictionary } from "./search-user-dictionary";

type Progress = (received: number, total: number) => void;
const invalid = () => new Error("検索辞書を読み込めませんでした。");

async function download(request: DictionaryFetch, release: Release, path: string, signal: AbortSignal, progress: Progress) {
  const {version, size, sha256} = release;
  const url = `https://github.com/lindera/lindera/releases/download/v${version}/lindera-ipadic-neologd-${version}.zip`;
  const response = await request(url, {signal});
  if (response.status !== 200 || !response.body) throw invalid();
  const file = await open(path, "wx", 0o600);
  const reader = response.body.getReader();
  const hasher = new Bun.CryptoHasher("sha256");
  let received = 0;
  try {
    while (true) {
      const {done, value} = await reader.read();
      signal.throwIfAborted();
      if (done) break;
      received += value.byteLength;
      if (received > size) throw invalid();
      hasher.update(value);
      await file.writeFile(value);
      progress(received, size);
    }
    if (received !== size || hasher.digest("hex") !== sha256) throw invalid();
  } finally {
    await reader.cancel().catch(() => {});
    await file.close();
  }
}

export class SearchDictionaries {
  readonly user: UserDictionary;
  readonly catalog: SearchCatalog;
  private readonly directory: string;

  constructor(root: string, private executable: string, private request: DictionaryFetch = fetch,
    private analyze = openSearchAnalyzer) {
    this.directory = join(root, "Search");
    this.user = new UserDictionary(this.directory);
    this.catalog = new SearchCatalog(this.directory, request);
  }

  open: OpenAnalyzer = async ({system, user}, signal) => {
    if (system !== null && !supported(system)) throw invalid();
    const path = system ? join(this.directory, system) : undefined;
    if (path && !await isDictionary(path)) throw invalid();
    return this.analyze(this.executable, {system: path, user: user ? await this.user.snapshot(user) : undefined}, signal);
  };

  async validate(selection: DictionarySelection, signal: AbortSignal) {
    const analyzer = await this.open(selection, signal);
    analyzer.close();
    signal.throwIfAborted();
  }

  async install(id: string, signal: AbortSignal, progress: Progress) {
    if (!supported(id)) throw invalid();
    const target = join(this.directory, id);
    if (await isDictionary(target)) return;
    const release = (await this.catalog.load()).find(candidate => releaseId(candidate) === id);
    if (!release) throw invalid();
    const staging = await mkdtemp(join(this.directory, ".install-"));
    try {
      const archive = join(staging, "dictionary.zip");
      await download(this.request, release, archive, AbortSignal.any([signal, AbortSignal.timeout(300_000)]), progress);
      signal.throwIfAborted();
      const unpack = Bun.spawn(["/usr/bin/tar", "-xf", archive, "-C", staging], {signal, stdout: "ignore", stderr: "ignore"});
      if (await unpack.exited !== 0) throw invalid();
      const system = join(staging, "lindera-ipadic-neologd");
      if (!await isDictionary(system)) throw invalid();
      const analyzer = await this.analyze(this.executable, {system}, signal);
      analyzer.close();
      signal.throwIfAborted();
      await rename(system, target);
    } finally {
      await rm(staging, {recursive: true, force: true});
    }
  }
}
