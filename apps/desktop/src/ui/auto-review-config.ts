import type { ChatClient } from "../contract/chat-window";
import type { AutoReviewConfig } from "../contract/gateway";
import { requestError } from "./language-core";

export type ReviewAPI=Pick<ChatClient,"autoReviewConfig"|"saveAutoReview"|"models"|"gateways">;

export async function readReviewConfig(api:ReviewAPI) {
  const [config,items,hosts]=await Promise.allSettled([api.autoReviewConfig({}),api.models({piOnly:true}),api.gateways({})]);
  const failure=[config,items,hosts].find(result=>result.status==="rejected");
  return {
    config:config.status==="fulfilled" ? config.value : undefined,
    models:items.status==="fulfilled" ? items.value : [],
    accounts:hosts.status==="fulfilled" ? hosts.value : [],
    error:failure ? requestError(failure.reason) : "",
  };
}

export function reviewChanged(previous?:AutoReviewConfig,draft?:AutoReviewConfig) {
  return !!previous && !!draft && (previous.reviewModel!==draft.reviewModel ||
    previous.reviewProvider!==draft.reviewProvider || previous.triageHost!==draft.triageHost);
}
