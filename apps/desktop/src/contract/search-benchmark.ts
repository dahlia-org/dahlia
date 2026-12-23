import type { Request } from "./request";
import type { SearchWeights } from "./search";

export type RankingSample = {generatedAt: number; meetings: number; queries: number};
export type RankingScore = {weights: SearchWeights; ndcg: number; mrr: number};
export type RankingComparison = {current: RankingScore; standard: RankingScore; recommended: RankingScore};
export type RankingOutcome =
  | {status: "ready"; sample: RankingSample; comparison: RankingComparison}
  | {status: "cancelled" | "empty" | "insufficient" | "stale"};

export type RankingRequests = {
  rankingSample: Request<{}, RankingSample | null>;
  measureRanking: Request<{run: string; reuse: boolean; weights: SearchWeights}, RankingOutcome>;
  cancelRanking: Request<{run: string}>;
  forgetRankingSample: Request<{}>;
};
