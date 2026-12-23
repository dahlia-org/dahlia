import type { Database } from "bun:sqlite";
import { defaultWeights, normalizeSearch, type SearchWeights } from "../contract/search";
import type { RankingOutcome } from "../contract/search-benchmark";
import { readSearchFields, searchBatches } from "./meeting-search";
import { judgmentFingerprint, makeJudgments, type Judgment } from "./search-judgments";
import { QueryMatches, RankedPage } from "./search-ranking";
import { compareRankings, rankingCutoff, rankingMetrics } from "./ranking-evaluation";
import { RankingSamples } from "./ranking-sample";
import type { SearchIndex } from "./search-index";
import type { LexicalMatches } from "./search-lexicon";

type QueryResults = Judgment & {rows: {id: string; match: QueryMatches}[]};

function* collectResults(db: Database, workspace: string, judgments: Judgment[], words: (LexicalMatches | undefined)[]) {
  const queries: QueryResults[] = judgments.map(judgment => ({...judgment, rows: []}));
  for (const batch of searchBatches(db, workspace)) {
    for (const meeting of batch) {
      const matches = queries.map((query, index) => new QueryMatches(query.terms, words[index]?.size));
      yield* readSearchFields(db, meeting, {
        add(field, text, image) {
          if (!text) return;
          const normalized = normalizeSearch(text);
          matches.forEach((match, index) => match.add(field, normalized, text, meeting.id, words[index], image));
        },
      });
      matches.forEach((match, index) => {
        if (match.score(defaultWeights)) queries[index]!.rows.push({id: meeting.id, match});
      });
      yield;
    }
  }
  return queries;
}

function* evaluate(queries: QueryResults[], weights: SearchWeights) {
  let ndcg = 0, mrr = 0;
  for (const {grades, rows} of queries) {
    const page = new RankedPage<string>(0, rankingCutoff);
    let processed = 0;
    for (const {id, match} of rows) {
      const score = match.score(weights);
      if (score) page.add({score, hit: id});
      if (++processed % 256 === 0) yield;
    }
    const metrics = rankingMetrics(page.page().items, grades);
    ndcg += metrics.ndcg;
    mrr += metrics.mrr;
  }
  return {weights, ndcg: ndcg / queries.length, mrr: mrr / queries.length};
}

async function compute<Result>(steps: Generator<void, Result>, signal: AbortSignal): Promise<Result> {
  while (true) {
    await Bun.sleep(0);
    const deadline = performance.now() + 4;
    do {
      signal.throwIfAborted();
      const step = steps.next();
      if (step.done) return step.value;
    } while (performance.now() < deadline);
  }
}

export class SearchBenchmark {
  private samples: RankingSamples;

  constructor(private db: Database, private workspace: string, private index: SearchIndex) {
    this.samples = new RankingSamples(db, workspace);
  }

  info() { return this.samples.read()?.info ?? null; }
  clear() { this.samples.clear(); }

  private async measure(reuse: boolean, weights: SearchWeights, signal: AbortSignal): Promise<RankingOutcome> {
    const saved = reuse ? this.samples.read() : null;
    if (reuse && !saved) return {status: "stale"};
    const meetings = await compute(this.samples.collect(saved?.ids), signal);
    if (!meetings) return {status: "stale"};
    if (!meetings.length) return {status: "empty"};
    const judgments = makeJudgments(meetings);
    const fingerprint = judgmentFingerprint(judgments);
    if (saved && fingerprint !== saved.fingerprint) return {status: "stale"};
    if (!judgments.length) return {status: "insufficient"};
    const words = [];
    for (const {terms} of judgments) words.push(await this.index.query(terms.join(" "), "all", signal));
    const queries = await compute(collectResults(this.db, this.workspace, judgments, words), signal);
    words.length = 0;
    const comparison = await compute(compareRankings(weights, candidate => evaluate(queries, candidate)), signal);
    signal.throwIfAborted();
    const sample = saved?.info ?? {generatedAt: Date.now(), meetings: meetings.length, queries: judgments.length};
    if (!saved) this.samples.save({info: sample, ids: meetings.map(meeting => meeting.id), fingerprint});
    return {status: "ready", comparison, sample};
  }

  async run(reuse: boolean, weights: SearchWeights, signal: AbortSignal): Promise<RankingOutcome> {
    try {
      return await this.measure(reuse, weights, signal);
    } catch (error) {
      if (signal.aborted) return {status: "cancelled"};
      throw error;
    }
  }
}
