import type { Database } from "bun:sqlite";
import type { DictionarySelection, OpenAnalyzer, SearchAnalyzer } from "../contract/search-dictionary";
import type { IndexSlot } from "./search-schema";
import { SearchProjection } from "./search-projection";

export const unavailable = () => new Error("検索索引を利用できません。設定の「検索」で再構築してください。");
export type Generation = DictionarySelection & {slot: IndexSlot};

function contention(error: unknown) {
  const code = (error as {code?: string})?.code;
  return code?.startsWith("SQLITE_BUSY") || code?.startsWith("SQLITE_LOCKED");
}

export class IndexGeneration {
  readonly controller = new AbortController();
  readonly projection: SearchProjection;
  private analyzer?: Promise<SearchAnalyzer>;
  private work?: Promise<void>;
  private retryAt = 0;
  private openFailures = 0;
  private reopenAt = 0;

  constructor(db: Database, readonly config: Generation, private open: OpenAnalyzer, private busy: () => boolean) {
    this.projection = new SearchProjection(db, config.slot);
  }

  close() {
    this.controller.abort();
    this.release();
  }

  private release(source = this.analyzer) {
    if (source !== this.analyzer) return;
    void this.analyzer?.then(analyzer => analyzer.close(), () => {});
    this.analyzer = undefined;
  }

  load() {
    const {signal} = this.controller;
    signal.throwIfAborted();
    if (performance.now() < this.reopenAt) throw unavailable();
    return this.analyzer ??= this.open(this.config, signal).then(analyzer => {
      this.openFailures = this.reopenAt = 0;
      return analyzer;
    }, error => {
      this.analyzer = undefined;
      this.reopenAt = ++this.openFailures >= 5 ? Infinity : performance.now() + 30_000;
      throw error;
    });
  }

  get needsRepair() { return this.openFailures > 0; }

  async tokens(query: string, signal?: AbortSignal) {
    for (let attempt = 0; ; attempt++) {
      signal?.throwIfAborted();
      const source = this.load();
      try {
        const [tokens] = await (await source).tokenize([query], signal);
        return [...new Set(tokens!.map(token => token.word).filter(Boolean))];
      } catch (error) {
        signal?.throwIfAborted();
        this.controller.signal.throwIfAborted();
        this.release(source);
        if (this.needsRepair) throw unavailable();
        if (attempt) throw error;
      }
    }
  }

  async writable() {
    while (this.busy()) {
      this.controller.signal.throwIfAborted();
      await Bun.sleep(25);
    }
  }

  drain() {
    return this.work ??= this.process().finally(() => { this.work = undefined; });
  }

  private async process() {
    const {projection, controller: {signal}} = this;
    while (!signal.aborted) {
      while (performance.now() < this.retryAt) {
        signal.throwIfAborted();
        await Bun.sleep(250);
      }
      signal.throwIfAborted();
      let job: ReturnType<SearchProjection["pending"]> = null;
      let source: Promise<SearchAnalyzer> | undefined;
      const cleanupOnly = performance.now() < this.reopenAt;
      try {
        job = projection.pending(cleanupOnly);
        if (!job) return;
        await projection.update(job, () => source = this.load(), signal, () => this.writable());
      } catch (error) {
        signal.throwIfAborted();
        if (contention(error)) {
          this.retryAt = performance.now() + 30_000;
          continue;
        }
        if (!job) throw unavailable();
        if (source) this.release(source);
        if (this.needsRepair && !cleanupOnly) continue;
        await this.writable();
        signal.throwIfAborted();
        try { projection.retry(job); }
        catch (failure) {
          if (!contention(failure)) throw failure;
          this.retryAt = performance.now() + 30_000;
        }
        await Bun.sleep(50);
      }
      await Bun.sleep(0);
    }
    signal.throwIfAborted();
  }
}
