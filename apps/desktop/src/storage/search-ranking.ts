import type { Meeting, SearchHit } from "../contract/library";
import { normalizeSearch, type SearchField, type SearchWeights } from "../contract/search";
import type { LexicalMatches } from "./search-lexicon";

export type ImageField = {id: string; source: "ocr" | "caption"};

type Evidence = {field: SearchField; text: string; term: string; index: number; shot?: string};
type Ranked<Hit> = {score: number; hit: Hit};
type TermCounts = Partial<Record<SearchField, number>>;

function collectMatches(terms: string[], counts: TermCounts[], field: SearchField, normalized: string) {
  let first: {term: string; index: number} | undefined;
  terms.forEach((term, position) => {
    const index = normalized.indexOf(term);
    if (index < 0) return;
    first ??= {term, index};
    const frequencies = counts[position] ??= {};
    let count = frequencies[field] ?? 0;
    for (let at = index; at >= 0; at = normalized.indexOf(term, at + term.length)) count++;
    frequencies[field] = count;
  });
  return first;
}

function matchScore(counts: TermCounts[], weights: SearchWeights) {
  let score = 0;
  for (const term of counts) {
    if (!term) return 0;
    let frequency = 0;
    for (const key in term) {
      const field = key as SearchField;
      frequency += weights[field] * term[field]!;
    }
    if (!frequency) return 0;
    score += frequency / (1.2 + frequency);
  }
  return score;
}

export class QueryMatches {
  private readonly counts: TermCounts[];
  private readonly lemmas: TermCounts[];

  constructor(private readonly terms: string[], wordCount = 0) {
    this.counts = new Array(terms.length);
    this.lemmas = new Array(wordCount);
  }

  add(field: SearchField, normalized: string, text: string, id: string, words?: LexicalMatches, image?: ImageField) {
    const literal = collectMatches(this.terms, this.counts, field, normalized);
    const lemma = image ? words?.lookup(image.id, image.source, text)
      : field !== "transcript" && field !== "image" ? words?.lookup(id, field, text) : undefined;
    lemma?.counts.forEach((count, index) => {
      if (!count) return;
      const frequencies = this.lemmas[index] ??= {};
      frequencies[field] = (frequencies[field] ?? 0) + count;
    });
    return {literal, lemma};
  }

  literalScore(weights: SearchWeights) { return matchScore(this.counts, weights); }
  lemmaScore(weights: SearchWeights) { return matchScore(this.lemmas, weights); }
  score(weights: SearchWeights) { return this.literalScore(weights) || this.lemmaScore(weights); }
}

function originalSpan({text, index, term}: Pick<Evidence,"text"|"index"|"term">) {
  const end = index + term.length;
  if (text.slice(index, end) === term || normalizeSearch(text.slice(index, end)) === term) return [index, end] as const;
  let position = 0, start = 0;
  const segments = new Intl.Segmenter("ja", {granularity: "grapheme"}).segment(text);
  for (const part of segments) {
    if (position <= index) start = part.index;
    position += normalizeSearch(part.segment).length;
    if (position >= end) return [start, part.index + part.segment.length] as const;
  }
  return [index, end] as const;
}

export function matchPreview(evidence: Pick<Evidence,"text"|"index"|"term">) {
  const {text} = evidence;
  const [start, end] = originalSpan(evidence);
  const before = Math.max(0, start - 22);
  const after = Math.min(text.length, end + 60);
  const excerpt = (before ? "…" : "") + text.slice(before, after).replace(/\s+/g, " ").trim() + (after < text.length ? "…" : "");
  return {matchText: text.slice(start, end), excerpt};
}

export class MeetingMatch {
  private matches: QueryMatches;
  private literal?: Evidence;
  private lemma?: Evidence;

  constructor(terms: string[], private weights: SearchWeights, private id: string, private words?: LexicalMatches) {
    this.matches = new QueryMatches(terms, words?.size);
  }

  add(field: SearchField, text: string | null, image?: ImageField) {
    const weight = this.weights[field];
    if (!weight || !text) return;
    const {literal, lemma} = this.matches.add(field, normalizeSearch(text), text, this.id, this.words, image);
    if (literal && (!this.literal || weight > this.weights[this.literal.field])) this.literal = {field, text, ...literal, shot: image?.id};
    if (lemma && (!this.lemma || weight > this.weights[this.lemma.field])) this.lemma = {field, ...lemma, shot: image?.id};
  }

  result(meeting: Meeting, published: boolean): Ranked<SearchHit> | undefined {
    const literal = this.matches.literalScore(this.weights);
    const evidence = literal ? this.literal : this.lemma;
    const score = literal || this.matches.lemmaScore(this.weights);
    if (!score || !evidence) return;
    const {field, shot} = evidence;
    return {score, hit: published ? meeting : {...meeting, matched: field, shot, ...matchPreview(evidence)}};
  }
}

export class RankedPage<Hit = SearchHit> {
  private rows: Ranked<Hit>[] = [];
  private total = 0;

  constructor(private offset: number, private limit: number) {}

  add(row: Ranked<Hit> | undefined) {
    if (!row) return;
    this.total++;
    this.rows.push(row);
    if (this.rows.length >= this.offset + this.limit + 128) this.trim();
  }

  private trim() {
    this.rows.sort((left, right) => right.score - left.score);
    this.rows.length = Math.min(this.rows.length, this.offset + this.limit);
  }

  page() {
    this.trim();
    return {items: this.rows.slice(this.offset).map(row => row.hit), more: this.total > this.offset + this.limit};
  }
}
