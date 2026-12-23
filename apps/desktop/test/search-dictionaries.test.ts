import { expect, test } from "bun:test";
import { mkdir, readdir } from "node:fs/promises";
import { join } from "node:path";
import type { DictionaryOperation } from "../src/contract/search-dictionary";
import { dictionaryRequests } from "../src/main/search-dictionaries";
import { SearchDictionaries } from "../src/platform/search-dictionaries";
import { releaseId, type DictionaryFetch } from "../src/platform/search-catalog";
import { dictionaryEntries } from "../src/platform/search-user-dictionary";
import { LibraryFixture } from "./fixtures/library";

const unavailable = async () => new Response(null, {status: 503});
const analyzer = async () => ({async tokenize(fields: string[]) { return fields.map(() => []); }, close() {}});
const seed = "Databricks,カスタム名詞,データブリックス\n";
const csv = '\uFEFF"Dahlia, App",カスタム名詞,ダリア\r\n会議,0,0,0,名詞,一般,*,*,*,*,会議,カイギ,カイギ\r\n';

function service(fixture: LibraryFixture, files: SearchDictionaries, choose = async (): Promise<string | undefined> => undefined) {
  const index = fixture.store.searchIndex;
  const {handlers, close} = dictionaryRequests({index, files, choose, show() {}, changed() {}});
  const status = () => handlers.searchDictionaries({});
  async function change(operation: DictionaryOperation, system?: string | null, run = "action") {
    const {revision} = await status();
    await handlers.changeSearchDictionary({operation, system, run, revision});
    const deadline = Date.now() + 3000;
    while ((await handlers.searchIndexProgress({})).task?.state === "running") {
      if (Date.now() > deadline) throw new Error("Dictionary operation timed out");
      await Bun.sleep(5);
    }
    return (await status()).progress.task?.state;
  }
  return {status, change, handlers, close};
}

test("CSV accepts quoted fields, BOM, CRLF and IPADIC rows and rejects malformed, oversized or non-UTF8 inputs", async () => {
  expect(await dictionaryEntries(Buffer.from(csv))).toBe(2);
  expect(await dictionaryEntries(Buffer.from('"a""b",名詞,エー\n\n'))).toBe(1);
  expect(await dictionaryEntries(Buffer.from("\r\n"))).toBe(0);
  for (const invalid of ['"open,名詞,テスト', '"closed"next,名詞,テスト', 'a"b,名詞,テスト', "a,b", "a, ,c", "a,b,c,d", "a,b,c\0", ",,,,,,,,,,,,", "a,".repeat(14)]) {
    await expect(dictionaryEntries(Buffer.from(invalid))).rejects.toThrow();
  }
  await expect(dictionaryEntries(Uint8Array.of(255))).rejects.toThrow();
  await expect(dictionaryEntries(new Uint8Array(10 * 1024 * 1024 + 1))).rejects.toThrow();
});

test("only rebuilding applies an immutable CSV; clearing preserves an empty source across restarts", async () => {
  using fixture = new LibraryFixture();
  const files = new SearchDictionaries(fixture.root, "unused", unavailable, analyzer);
  const source = join(fixture.root, "import.csv");
  await Bun.write(source, csv);
  const app = service(fixture, files, async () => source);
  expect(await app.status()).toMatchObject({entries: 1, active: {user: null}, selected: {user: Bun.SHA256.hash(seed, "hex")}});
  expect(await app.change("import")).toBe("done");
  await Bun.write(source, seed);
  const hash = Bun.SHA256.hash(csv, "hex");
  expect(await app.status()).toMatchObject({entries: 2, active: {user: null}, selected: {user: hash}});
  expect(await Bun.file(files.user.path).bytes()).toEqual(new Uint8Array(Buffer.from(csv)));
  expect(await app.change("rebuild")).toBe("done");
  expect(await app.change("clear")).toBe("done");
  expect(await app.status()).toMatchObject({entries: 0, active: {user: hash}, selected: {user: null}});
  app.close();
  fixture.reopen();
  const again = service(fixture, files);
  expect(await again.status()).toMatchObject({entries: 0, active: {user: hash}, selected: {user: null}});
  const snapshot = await files.user.snapshot(hash);
  expect(await Bun.file(snapshot).bytes()).toEqual(new Uint8Array(Buffer.from(csv)));
  await Bun.write(snapshot, seed);
  await expect(files.user.snapshot(hash)).rejects.toThrow();
  expect(await again.change("rebuild")).toBe("done");
  expect((await again.status()).active.user).toBeNull();
  expect(await Bun.file(files.user.path).text()).toBe("");
});

test("picker cancellation, conflicting manual edits and rejected or invalid CSV leave the previous dictionary alone", async () => {
  using fixture = new LibraryFixture();
  const source = join(fixture.root, "incoming.csv");
  let reject = false;
  const files = new SearchDictionaries(fixture.root, "unused", unavailable, async (_, paths) => {
    if (reject && paths.user) throw new Error("unsupported input");
    return analyzer();
  });
  let pick: () => Promise<string | undefined> = async () => undefined;
  const app = service(fixture, files, () => pick());
  expect(await app.change("rebuild")).toBe("done");
  const before = await app.status();
  expect(await app.change("import")).toBe("cancelled");
  pick = async () => source;
  await Bun.write(source, "bad");
  expect(await app.change("import")).toBe("invalid");
  await Bun.write(source, csv);
  reject = true;
  expect(await app.change("import")).toBe("invalid");
  expect(await Bun.file(files.user.path).text()).toBe(seed);
  reject = false;
  pick = async () => { await Bun.write(files.user.path, "editing"); return source; };
  expect(await app.change("import")).toBe("changed");
  expect(await Bun.file(files.user.path).text()).toBe("editing");
  expect(await app.change("rebuild")).toBe("invalid");
  expect(await app.status()).toMatchObject({invalid: true, active: before.active});
  expect(await app.change("clear")).toBe("done");
  expect((await app.status()).invalid).toBeFalse();
});

const published = (version: string, bytes: Uint8Array) => ({tag_name: `v${version}`, draft: false, prerelease: false,
  assets: [{name: `lindera-ipadic-neologd-${version}.zip`, digest: `sha256:${Bun.SHA256.hash(bytes, "hex")}`, size: bytes.length}]});

test("an offline refresh can precede setup of the user dictionary", async () => {
  using fixture = new LibraryFixture();
  const files = new SearchDictionaries(fixture.root, "unused", unavailable, analyzer);
  const app = service(fixture, files);
  const result = await app.handlers.refreshSearchCatalog({});
  expect(result.cached).toBeTrue();
  expect(result.releases.length).toBeGreaterThan(0);
  expect(result.releases.every(release => !release.installed)).toBeTrue();
  expect(await Bun.file(files.user.path).exists()).toBeFalse();
});

test("catalog filters and orders compatible releases, retains old installations and tolerates offline or malformed caches", async () => {
  using fixture = new LibraryFixture();
  const bytes = Buffer.from("test");
  const entries = ["5.2.2", "7.0.0", "6.2.0", "6.11.0", "6.2.0", "6.4.0", "6.3.0"].map(version => published(version, bytes));
  entries.push({...published("6.22.0", bytes), prerelease: true}, {...published("6.21.0", bytes), draft: true});
  const files = new SearchDictionaries(fixture.root, "unused", async () => Response.json(entries), analyzer);
  const directory = join(fixture.root, "Search");
  const old = releaseId({version: "5.2.2", size: bytes.length, sha256: Bun.SHA256.hash(bytes, "hex")});
  await Bun.write(join(directory, old, "metadata.json"), "{}");
  const app = service(fixture, files);
  const {releases, cached} = await app.handlers.refreshSearchCatalog({});
  expect(cached).toBeFalse();
  expect(releases.map(item => item.version)).toEqual(["6.11.0", "6.4.0", "6.3.0", "5.2.2"]);
  expect(releases.at(-1)?.installed).toBeTrue();
  for (const id of [old, "unknown", "../", undefined]) expect(await app.change("select", id)).toBe("failed");
  expect((await app.status()).selected.system).toBeNull();
  const offline = new SearchDictionaries(fixture.root, "unused", unavailable, analyzer);
  expect(await offline.catalog.refresh()).toBeFalse();
  expect(await offline.catalog.options()).toEqual(releases);
  await Bun.write(join(directory, "neologd-releases.json"), JSON.stringify([{version: ["6.99.0"], sha256: "a".repeat(64), size: 1}]));
  expect((await new SearchDictionaries(fixture.root, "unused", unavailable, analyzer).catalog.load())[0]!.version).toBe("6.2.0");
});

test("download size, digest, extraction and real loader acceptance precede selection and explicit activation", async () => {
  using fixture = new LibraryFixture();
  const folder = "lindera-ipadic-neologd";
  await mkdir(join(fixture.root, folder));
  await Bun.write(join(fixture.root, folder, "metadata.json"), "{}");
  const archive = Bun.spawnSync(["/usr/bin/tar", "-czf", "-", "-C", fixture.root, folder]);
  expect(archive.exitCode).toBe(0);
  const bytes = archive.stdout;
  let body: Uint8Array = bytes.subarray(1);
  let downloads = 0, accept = false;
  const request: DictionaryFetch = async url => {
    if (url.startsWith("https://api.github.com/")) return Response.json([published("6.7.0", bytes)]);
    downloads++;
    return new Response(Uint8Array.from(body));
  };
  const files = new SearchDictionaries(fixture.root, "unused", request, async (_, paths) => {
    if (paths.system && !accept) throw new Error("incompatible");
    return analyzer();
  });
  const app = service(fixture, files);
  const {id} = (await app.handlers.refreshSearchCatalog({})).releases[0]!;
  expect(await app.change("select", id)).toBe("failed");
  body = new Uint8Array(bytes.length);
  expect(await app.change("select", id)).toBe("failed");
  body = bytes;
  expect(await app.change("select", id)).toBe("failed");
  expect((await app.status()).selected.system).toBeNull();
  accept = true;
  expect(await app.change("select", id)).toBe("done");
  expect(await app.status()).toMatchObject({active: {system: null}, selected: {system: id}, releases: [{id, installed: true}]});
  expect(await app.change("rebuild")).toBe("done");
  expect(await app.change("select", null)).toBe("done");
  expect(await app.status()).toMatchObject({active: {system: id}, selected: {system: null}});
  expect(await app.change("select", id)).toBe("done");
  expect(downloads).toBe(4);
  expect((await readdir(join(fixture.root, "Search"))).some(name => name.startsWith(".install-"))).toBeFalse();
});

test("only a matching cancellation stops a download, with no activation or partial install", async () => {
  using fixture = new LibraryFixture();
  const started = Promise.withResolvers<AbortSignal>();
  const files = new SearchDictionaries(fixture.root, "unused", async (_, options) => {
    const signal = options.signal!;
    started.resolve(signal);
    return new Promise((_, reject) => signal.addEventListener("abort", () => reject(signal.reason)));
  }, analyzer);
  const app = service(fixture, files);
  const before = await app.status();
  const action = app.change("select", before.releases[0]!.id);
  const signal = await started.promise;
  await app.handlers.cancelSearchDictionary({run: "another"});
  expect(signal.aborted).toBeFalse();
  expect(() => app.handlers.changeSearchDictionary({operation: "clear", run: "second", revision: before.revision})).toThrow();
  await app.handlers.cancelSearchDictionary({run: "action"});
  expect(await action).toBe("cancelled");
  expect(await app.status()).toMatchObject({active: before.active, selected: before.selected, releases: before.releases});
  expect((await readdir(join(fixture.root, "Search"))).some(name => name.startsWith(".install-"))).toBeFalse();
});
