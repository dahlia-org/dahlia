import type { Handlers } from "../contract/request";
import type { RankingRequests } from "../contract/search-benchmark";
import { checkedWeights } from "../contract/search";
import type { SearchBenchmark } from "../storage/search-benchmark";

export function rankingRequests(benchmark: SearchBenchmark): Handlers<RankingRequests> {
  let active: {run: string; controller: AbortController} | undefined;
  return {
    rankingSample: () => benchmark.info(),
    async measureRanking({run, reuse, weights}) {
      if (typeof run !== "string" || !run || typeof reuse !== "boolean") throw new Error("検索条件を確認してください。");
      active?.controller.abort();
      const controller = new AbortController();
      active = {run, controller};
      try {
        return await benchmark.run(reuse, checkedWeights(weights), controller.signal);
      } finally {
        if (active?.controller === controller) active = undefined;
      }
    },
    cancelRanking({run}) { if (active?.run === run) active?.controller.abort(); },
    forgetRankingSample() {
      active?.controller.abort();
      benchmark.clear();
    },
  };
}
