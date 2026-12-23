import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { defaultWeights, searchFields, type SearchWeights } from "../src/contract/search";
import { rankingRequests } from "../src/main/search-benchmark";
import { compareRankings, rankingMetrics } from "../src/storage/ranking-evaluation";
import { makeJudgments } from "../src/storage/search-judgments";
import { databaseName } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";

const titlesOnly = Object.fromEntries(searchFields.map(field => [field, Number(field === "title")])) as SearchWeights;
const measure = (reuse = false, weights = defaultWeights) => ({run: crypto.randomUUID(), reuse, weights});

test("example generation excludes numbers and punctuation and limits terms, grades and query count", () => {
  const meetings = Array.from({length: 30}, (_, index) => ({id: `${index}`, fields: {
    title: `朝会 #${index}`, note: `改善${index}`, participants: "12:34 / 9999", summary: "—　…",
  }}));
  const judgments = makeJudgments(meetings);
  expect(judgments).toHaveLength(20);
  expect(judgments[0]?.terms).toEqual(["朝会"]);
  expect([...judgments[0]!.grades]).toEqual([["0", 3], ["1", 2], ["2", 2], ["3", 2], ["4", 2]]);
  expect(new Set(judgments.map(query => query.terms.join(" "))).size).toBe(20);
  expect(makeJudgments([{id: "one", fields: {title: "123 - # $"}}])).toEqual([]);
  const long = makeJudgments([{id: "two", fields: {title: "ＷＩＤＴＨ " + "大切なこと".repeat(20)}}]);
  expect(long[0]!.terms[0]).toBe("width");
  expect([...long[0]!.terms.join(" ")]).toHaveLength(48);
});

test("discounted gain and reciprocal rank use only the first ten results", () => {
  const grades = new Map([["exact", 3], ["related", 2]]);
  expect(rankingMetrics(["exact", "related"], grades)).toEqual({ndcg: 1, mrr: 1});
  expect(rankingMetrics([...Array(10).fill("other"), "exact"], grades)).toEqual({ndcg: 0, mrr: 0});
  const result = rankingMetrics(["other", "related", "exact"], grades);
  expect(result.mrr).toBe(0.5);
  expect(result.ndcg).toBeCloseTo((3 / Math.log2(3) + 7 / 2) / (7 + 3 / Math.log2(3)), 8);
});

test("ranking optimization prefers gain, breaks ties by reciprocal rank and keeps untested fields unchanged", () => {
  const visited = new Set<string>();
  const weights = {...defaultWeights, note: 3, canvas: 7};
  const run = compareRankings(weights, function* (candidate) {
    const key = JSON.stringify(candidate);
    expect(visited.has(key)).toBe(false);
    visited.add(key);
    return {weights: candidate, ndcg: candidate.title === 6 ? 0.9 : 0.8, mrr: candidate.note === 4 ? 1 : 0.5};
  });
  let step = run.next();
  while (!step.done) step = run.next();
  expect(step.value.recommended).toEqual({weights: {...weights, title: 6, note: 4}, ndcg: 0.9, mrr: 1});
  expect(visited.size).toBeLessThanOrEqual(2 + 3 * 6 * searchFields.length);
});

test("local evaluation shares active search fields, leaves settings untouched and persists only reproducible sample metadata", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const shot = store.addShot(id, Uint8Array.of(1), 2000);
  store.documents.annotate({id, shot, caption: "非表示", hidden: true});
  store.library.organize({id: other, trashed: true});
  store.documents.save({id, kind: "summary", base: null, body: "最初"});
  const current = store.documents.read({id, kind: "summary"}).current;
  store.documents.save({id, kind: "summary", base: current, body: "改訂"});
  const api = rankingRequests(store.searchBenchmark);
  const before = store.preferences.read();
  const result = await api.measureRanking(measure(false, titlesOnly));
  if (result.status !== "ready") throw new Error(result.status);
  expect(result.sample).toMatchObject({meetings: 1, queries: 3});
  expect(result.comparison.current.ndcg).toBeCloseTo(1 / 3);
  expect(result.comparison.standard.ndcg).toBe(1);
  expect(result.comparison.recommended.weights).toEqual(defaultWeights);
  expect(JSON.stringify(result)).not.toContain(id);
  expect(store.preferences.read()).toEqual(before);
  store.close();
  const db = new Database(join(fixture.root, databaseName), {readonly: true});
  const raw = db.query("SELECT * FROM ranking_samples").get();
  db.close();
  expect(JSON.stringify(raw)).not.toMatch(/朝会|予算|非表示|夕会|最初|改訂/);
  const reopened = fixture.reopen();
  const second = rankingRequests(reopened.searchBenchmark);
  expect(await second.rankingSample({})).toEqual(result.sample);
  reopened.materialize({id: crypto.randomUUID(), title: "新しい会議", note: "", created: 5000});
  expect(await second.measureRanking(measure(true))).toMatchObject({status: "ready", sample: result.sample});
  reopened.edit({id, title: "変更後", note: "予算"});
  expect(await second.measureRanking(measure(true))).toEqual({status: "stale"});
  expect(await second.measureRanking(measure())).toMatchObject({status: "ready", sample: {meetings: 2}});
  reopened.library.organize({id, trashed: true});
  expect(await second.measureRanking(measure(true))).toEqual({status: "stale"});
  await second.forgetRankingSample({});
  expect(fixture.reopen().searchBenchmark.info()).toBeNull();
});

test("an older cancellation cannot stop a newer run, and cancelled work cannot replace or restore samples", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const api = rankingRequests(store.searchBenchmark);
  const older = measure();
  const first = api.measureRanking(older);
  const second = api.measureRanking(measure());
  await api.cancelRanking(older);
  expect(await first).toEqual({status: "cancelled"});
  expect(await second).toMatchObject({status: "ready"});
  const previous = store.searchBenchmark.info();
  for (let index = 0; index < 70; index++) store.materialize({id: crypto.randomUUID(), title: `進捗${index}`, note: "", created: 3000 + index});
  const request = measure();
  const pending = api.measureRanking(request);
  await api.cancelRanking(request);
  expect(await pending).toEqual({status: "cancelled"});
  expect(store.searchBenchmark.info()).toEqual(previous);
  expect(await api.measureRanking(measure())).toMatchObject({status: "ready", sample: {meetings: 60, queries: 20}});
  const refreshing = api.measureRanking(measure());
  await api.forgetRankingSample({});
  expect(await refreshing).toEqual({status: "cancelled"});
  expect(store.searchBenchmark.info()).toBeNull();
});

test("empty and nonverbal meetings do not create a sample", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  store.library.organize({id: other, trashed: true});
  store.edit({id, title: "2026-12-22", note: ""});
  const api = rankingRequests(store.searchBenchmark);
  expect(await api.measureRanking(measure())).toEqual({status: "insufficient"});
  store.library.organize({id, trashed: true});
  expect(await api.measureRanking(measure())).toEqual({status: "empty"});
  expect(store.searchBenchmark.info()).toBeNull();
});
