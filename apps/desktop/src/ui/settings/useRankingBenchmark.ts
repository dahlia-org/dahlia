import { useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import { searchFields, type SearchWeights } from "../../contract/search";
import type { RankingOutcome, RankingRequests, RankingSample } from "../../contract/search-benchmark";

type Phase = "loading" | "idle" | "running" | "clearing";
type Outcome = RankingOutcome | {status: "failed"};

export function useRankingBenchmark(api: RequestClient<RankingRequests>, weights: SearchWeights) {
  const [sample, setSample] = useState<RankingSample | null>(null);
  const [phase, setPhase] = useState<Phase>("loading");
  const [outcome, setOutcome] = useState<Outcome>();
  const running = useRef<string | undefined>(undefined);
  const key = searchFields.map(field => weights[field]).join(",");

  useEffect(() => {
    let disposed = false;
    void api.rankingSample({}).then(value => {
      if (!disposed) setSample(value);
    }).catch(() => {
      if (!disposed) setOutcome({status: "failed"});
    }).finally(() => { if (!disposed) setPhase("idle"); });
    return () => { disposed = true; };
  }, [api]);

  useEffect(() => {
    setOutcome(undefined);
    setPhase(previous => previous === "running" ? "idle" : previous);
    return () => {
      const run = running.current;
      running.current = undefined;
      if (run) void api.cancelRanking({run}).catch(() => {});
    };
  }, [api, key]);

  async function measure(reuse: boolean) {
    if (phase !== "idle" || running.current) return;
    const run = crypto.randomUUID();
    running.current = run;
    setPhase("running");
    setOutcome(undefined);
    try {
      const result = await api.measureRanking({run, reuse, weights});
      if (run !== running.current) return;
      if (result.status === "ready") setSample(result.sample);
      setOutcome(result);
    } catch {
      if (run === running.current) {
        void api.cancelRanking({run}).catch(() => {});
        setOutcome({status: "failed"});
      }
    } finally {
      if (run === running.current) {
        running.current = undefined;
        setPhase("idle");
      }
    }
  }

  function cancel() {
    const run = running.current;
    if (run) void api.cancelRanking({run}).catch(() => {
      if (running.current === run) setOutcome({status: "failed"});
    });
  }

  async function clear() {
    if (phase !== "idle") return;
    setPhase("clearing");
    try {
      await api.forgetRankingSample({});
      setSample(null);
      setOutcome(undefined);
    } catch { setOutcome({status: "failed"}); }
    finally { setPhase("idle"); }
  }

  return {sample, phase, outcome, measure, cancel, clear};
}
