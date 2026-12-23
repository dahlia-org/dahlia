import type { ModelChoice } from "./provider";

export const delegationExcerpt=2000;
export type DelegationStatus="queued"|"running"|"completed"|"failed"|"cancelled"|"interrupted";
export type DelegationDelivery="pending"|"received"|"relaying"|"notified"|"held";
export type DelegationCard={
  id:string; title:string; created:number; status:DelegationStatus; delivery:DelegationDelivery;
  started:number|null; finished:number|null; prompt:string; summary:string|null;
};
export type Delegation=DelegationCard & {
  model:string; provider:string; excerpt:string|null; truncated:boolean; answerPages:number;
};
export type DelegationPage={items:DelegationCard[];next?:string};
export type HelperSummary=Pick<Delegation,"id"|"title"|"created"|"status"> & {kind:"helper"};
export type DelegationReview={kind:"delegation"} & (
  | {action:"launch"; title:string; prompt:string; destination:ModelChoice; recipient:ModelChoice; timeout?:number}
  | {action:"status"|"cancel"; item:Delegation}
);

export function delegationActive(item:Pick<Delegation,"status">) {
  return item.status==="queued" || item.status==="running";
}

export function notificationActive(item:Pick<Delegation,"status"|"delivery">) {
  return item.status==="completed" && (item.delivery==="pending" || item.delivery==="relaying");
}
