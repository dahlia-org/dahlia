import { defaultWeights, searchFields, type SearchWeights } from "../contract/search";
import type { RankingComparison, RankingScore } from "../contract/search-benchmark";

export const rankingCutoff = 10;
const weightGrid = [0, 1, 2, 4, 6, 10];

function discountedGain(grades: number[]) {
  return grades.slice(0, rankingCutoff).reduce((total, grade, index) => total + (2 ** grade - 1) / Math.log2(index + 2), 0);
}

export function rankingMetrics(ranked: string[], grades: Map<string, number>) {
  const ideal = discountedGain([...grades.values()].sort((left, right) => right - left));
  const actual = ranked.slice(0, rankingCutoff).map(id => grades.get(id) ?? 0);
  const first = actual.findIndex(grade => grade > 0);
  return {ndcg: ideal ? discountedGain(actual) / ideal : 0, mrr: first < 0 ? 0 : 1 / (first + 1)};
}

function isBetter(candidate: RankingScore, best: RankingScore) {
  const difference = candidate.ndcg - best.ndcg;
  return Math.abs(difference) > 0.0001 ? difference > 0 : candidate.mrr - best.mrr > 0.0001;
}

type Evaluator = (weights: SearchWeights) => Generator<void, RankingScore>;

export function* compareRankings(weights: SearchWeights, evaluate: Evaluator): Generator<void, RankingComparison> {
  const scores = new Map<string, RankingScore>();
  function* score(candidate: SearchWeights) {
    const key = searchFields.map(field => candidate[field]).join(",");
    const cached = scores.get(key);
    if (cached) return cached;
    const measured = yield* evaluate(candidate);
    scores.set(key, measured);
    yield;
    return measured;
  }
  const current = yield* score(weights);
  const standard = yield* score(defaultWeights);
  let best = isBetter(standard, current) ? standard : current;
  for (let pass = 0; pass < 3; pass++) {
    const previous = best;
    for (const field of searchFields) {
      for (const value of weightGrid) {
        if (best.weights[field] === value) continue;
        const candidate = {...best.weights, [field]: value};
        if (!Object.values(candidate).some(Boolean)) continue;
        const result = yield* score(candidate);
        if (isBetter(result, best)) best = result;
      }
    }
    if (previous === best) break;
  }
  return {current, standard, recommended: best};
}
