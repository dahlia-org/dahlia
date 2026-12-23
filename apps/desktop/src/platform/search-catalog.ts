import { mkdir, readFile, readdir } from "node:fs/promises";
import { join } from "node:path";
import type { DictionaryRelease } from "../contract/search-dictionary";
import { atomicWrite, isDictionary } from "./search-files";

export type DictionaryFetch = (url: string, options: RequestInit) => Promise<Response>;
export type Release = {version: string; sha256: string; size: number};
type Asset = {name: string; digest?: string; size: number};
type Entry = {tag_name: string; draft: boolean; prerelease: boolean; assets: Asset[]};
const bundled: Release[] = [
  {version: "6.2.0", sha256: "b941e41a27fee042fc932fb6d5ebc58946c1e5e9a21088b9e026e31964370070", size: 140_741_186},
  {version: "6.1.0", sha256: "e59d3db018ae0bb651e558c5ddfbbb2e0faddc0642091c2cfdfcfe86244318b1", size: 140_741_186},
  {version: "6.0.0", sha256: "b40f6e497005ded8ad7b2b5347990fb62314afbae0f57e0a6fe5f9e3623e6c70", size: 140_741_186},
];

const directoryPattern = /^neologd-(\d{1,9}\.\d{1,9}\.\d{1,9})-([0-9a-f]{64})$/;
export const releaseId = ({version, sha256}: Release) => `neologd-${version}-${sha256}`;
export const supported = (id: string) => directoryPattern.test(id) && id.startsWith("neologd-6.");
const newer = (left: {version: string}, right: {version: string}) => right.version.localeCompare(left.version, "en", {numeric: true});

function latest(releases: Release[]) {
  const versions = new Map<string, Release>();
  for (const release of releases) {
    if (typeof release?.version !== "string" || typeof release.sha256 !== "string" || !supported(releaseId(release)) ||
        !Number.isSafeInteger(release.size) || release.size <= 0 || release.size > 512 * 1024 * 1024) continue;
    if (!versions.has(release.version)) versions.set(release.version, release);
  }
  return [...versions.values()].sort(newer).slice(0, 3);
}

async function published(request: DictionaryFetch, signal: AbortSignal) {
  const candidates: Release[] = [];
  for (let page = 1; page <= 3; page++) {
    const response = await request(`https://api.github.com/repos/lindera/lindera/releases?per_page=100&page=${page}`,
      {signal, headers: {Accept: "application/vnd.github+json"}});
    if (response.status !== 200) throw new Error("catalog");
    const entries = await response.json() as Entry[];
    for (const item of entries) {
      if (item.draft !== false || item.prerelease !== false || !item.tag_name?.startsWith("v6.")) continue;
      const version = item.tag_name.slice(1);
      const archive = item.assets?.find(asset => asset.name === `lindera-ipadic-neologd-${version}.zip`);
      if (archive?.digest?.startsWith("sha256:")) candidates.push({version, sha256: archive.digest.slice(7), size: archive.size});
    }
    if (entries.length < 100 || latest(candidates).length === 3) break;
  }
  return latest(candidates);
}

export class SearchCatalog {
  private releases?: Release[];
  private source: string;
  private refreshing?: Promise<boolean>;

  constructor(private directory: string, private request: DictionaryFetch) {
    this.source = join(directory, "neologd-releases.json");
  }

  async load() {
    if (!this.releases) {
      let releases: Release[] = [];
      try { releases = latest(JSON.parse(await readFile(this.source, "utf8"))); } catch {}
      this.releases ??= releases.length ? releases : bundled;
    }
    return this.releases;
  }

  refresh() {
    return this.refreshing ??= this.fetchReleases().finally(() => { this.refreshing = undefined; });
  }

  private async fetchReleases() {
    try {
      const releases = await published(this.request, AbortSignal.timeout(30_000));
      if (!releases.length) return false;
      await mkdir(this.directory, {recursive: true, mode: 0o700});
      await atomicWrite(this.source, JSON.stringify(releases));
      this.releases = releases;
      return true;
    } catch { return false; }
  }

  async options() {
    const result = new Map<string, DictionaryRelease>();
    for (const release of await this.load()) {
      const id = releaseId(release);
      result.set(id, {id, version: release.version, size: release.size, installed: false});
    }
    const installed = await readdir(this.directory).catch(error => {
      if (error.code === "ENOENT") return [];
      throw error;
    });
    for (const id of installed) {
      const version = directoryPattern.exec(id)?.[1];
      if (!version || !await isDictionary(join(this.directory, id))) continue;
      result.set(id, {id, version, size: result.get(id)?.size ?? 0, installed: true});
    }
    return [...result.values()].sort(newer);
  }
}
