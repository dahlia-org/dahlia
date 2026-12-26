import type { Database } from "bun:sqlite";
import type { DictionarySelection, IndexProgress, OpenAnalyzer } from "../contract/search-dictionary";
import { searchTerms } from "../contract/search";
import { discardIndex, initializeIndex, type IndexSlot } from "./search-schema";
import { lexicalMatches, type SearchScope } from "./search-lexicon";
import { IndexGeneration, unavailable, type Generation } from "./search-generation";

function whileRequested<Result>(work: Promise<Result>, signal: AbortSignal) {
  return new Promise<Result>((resolve, reject) => {
    const cancel = () => reject(signal.reason);
    signal.addEventListener("abort", cancel, {once: true});
    if (signal.aborted) cancel();
    void work.then(resolve, reject).finally(() => signal.removeEventListener("abort", cancel));
  });
}

export class SearchIndex {
  private current?: IndexGeneration;
  private building?: IndexGeneration;
  private open?: OpenAnalyzer;
  private timer?: ReturnType<typeof setTimeout>;
  private abandoned?: IndexSlot;

  constructor(private db: Database, private busy: () => boolean) {}

  start(open: OpenAnalyzer) {
    this.close();
    this.open = open;
    const tick = () => {
      if (this.busy() || !this.open) return;
      try {
        const active = this.active();
        this.cleanup();
        if (active.projection.pending()) void active.drain().catch(() => {});
      } catch { return; }
    };
    tick();
    this.timer = setInterval(tick, 5000);
    this.timer.unref();
  }

  close() {
    clearInterval(this.timer);
    this.current?.close();
    this.building?.close();
    this.open = this.current = this.building = undefined;
    this.abandoned = undefined;
  }

  private cleanup() {
    const slot = this.abandoned;
    if (slot === undefined || this.busy() || this.current?.config.slot === slot) return;
    this.db.transaction(() => discardIndex(this.db, slot))();
    this.abandoned = undefined;
  }

  private active() {
    if (this.current) return this.current;
    if (!this.open) throw unavailable();
    const {db} = this;
    const saved = db.query<Generation, []>("SELECT slot,system,user FROM search_generations WHERE active=1").get();
    const config: Generation = saved ?? {slot: 0, system: null, user: null};
    const stale = db.query<{slot: IndexSlot}, []>("SELECT slot FROM search_generations WHERE active=0").get();
    if (stale) db.transaction(() => discardIndex(db, stale.slot))();
    if (!saved) initializeIndex(db, config.slot, config, true);
    return this.current = new IndexGeneration(db, config, this.open, this.busy);
  }

  selection(): DictionarySelection {
    const {system, user} = this.active().config;
    return {system, user};
  }

  revision() {
    return this.db.query<{value:number}, []>("SELECT value FROM search_revision WHERE id=1").get()!.value;
  }

  sourceRevision() {
    return this.db.query<{source:number}, []>("SELECT source FROM search_revision WHERE id=1").get()!.source;
  }

  preferred() {
    return this.db.query<{system:string|null}, []>("SELECT system FROM search_preference WHERE id=1").get()?.system ?? null;
  }

  select(system: string | null) {
    this.db.run<[string|null]>("INSERT OR REPLACE INTO search_preference VALUES(1,?)", [system]);
  }

  progress(): IndexProgress {
    const generation = this.building ?? this.active();
    return {...generation.projection.counts(), rebuilding: !!this.building, ...generation.needsRepair && {unavailable: true}};
  }

  async rebuild(selection: DictionarySelection, signal: AbortSignal) {
    const current = this.active();
    if (this.building || !this.open) throw unavailable();
    signal.throwIfAborted();
    const slot = current.config.slot === 0 ? 1 : 0;
    const next = new IndexGeneration(this.db, {...selection, slot}, this.open, this.busy);
    this.abandoned = undefined;
    this.building = next;
    const cancel = () => next.close();
    signal.addEventListener("abort", cancel, {once: true});
    try {
      await next.load();
      await next.writable();
      next.controller.signal.throwIfAborted();
      initializeIndex(this.db, slot, selection, false);
      do {
        await next.drain();
        if (next.needsRepair) throw unavailable();
        await next.writable();
        next.controller.signal.throwIfAborted();
      } while (next.projection.pending());
      if (next.projection.counts().failed) throw unavailable();
      this.db.transaction(() => {
        discardIndex(this.db, current.config.slot);
        this.db.run<[number]>("UPDATE search_generations SET active=1 WHERE slot=?", [slot]);
      })();
      this.current = next;
      current.close();
    } catch (error) {
      next.close();
      if (this.building === next) {
        this.abandoned = slot;
        this.cleanup();
      }
      throw error;
    } finally {
      signal.removeEventListener("abort", cancel);
      if (this.building === next) this.building = undefined;
    }
  }

  async query(query = "", scope: SearchScope = "all", signal?: AbortSignal) {
    signal?.throwIfAborted();
    if (!this.open || typeof query !== "string" || query.length > 1024 || !searchTerms(query).length || [...query.trim()].length < 2) return;
    const timeout = AbortSignal.timeout(30_000);
    const request = signal ? AbortSignal.any([signal, timeout]) : timeout;
    const active = this.active();
    const check = () => {
      signal?.throwIfAborted();
      if (this.current !== active) throw unavailable();
      if (timeout.aborted) throw new Error("検索語や期間を絞り込んでください。");
    };
    try {
      const words = await whileRequested(active.tokens(query, request), request);
      check();
      if (!words.length || words.length > 16) return;
      await whileRequested(active.drain(), request);
      check();
      if (active.projection.failed(scope)) throw unavailable();
      return await lexicalMatches(this.db, active.config.slot, words, scope, check);
    } catch (error) {
      check();
      throw error;
    }
  }
}
