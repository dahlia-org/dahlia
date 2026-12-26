import { delegationExcerpt, type Delegation, type DelegationReview } from "../../contract/delegations";
import { helperLabel } from "../agents/task-label";
import { translate } from "../language";
import { useDestinationLabel } from "../model-catalog";

const titles={launch:"ヘルパーに依頼",status:"ヘルパーの進捗を共有",cancel:"ヘルパーを中止"} as const;
const delivery={pending:"結果の共有待ち",relaying:"結果を整理中",received:"受け取り済み",notified:"完了",held:"回答のみ"} as const;

export function delegationTitle(review:DelegationReview) {
  return translate(review.action==="status" && review.item.excerpt ? "ヘルパーの結果を共有" : titles[review.action]);
}

export function delegationState(item:Pick<Delegation,"status"|"delivery">) {
  return item.status==="completed" ? translate(delivery[item.delivery]) : helperLabel(item.status);
}

export function DelegationDetails({review}:{review:DelegationReview}) {
  const modelLabel=useDestinationLabel();
  if (review.action==="launch") return <>
    <strong><bdi>{review.title}</bdi></strong>
    <small>{translate("依頼先 · {0}",modelLabel(review.destination))}</small>
    <pre dir="auto">{review.prompt}</pre>
    <small>{translate("この依頼文だけを送ります。会話履歴・添付ファイル・ツールは渡しません。")}</small>
    <p className="review-disclosure">{translate("結果の先頭 {0} 文字までを {1} に自動で返します。",delegationExcerpt,modelLabel(review.recipient))}</p>
    {review.timeout && <small>{translate("最長 {0} 秒待ちます。待機を終了しても依頼は続きます。",Math.ceil(review.timeout/1000))}</small>}
  </>;
  const {item}=review;
  return <>
    <strong><bdi>{item.title}</bdi></strong><small>{delegationState(item)} · {modelLabel(item)}</small>
    {review.action==="cancel" ? <p>{translate("この依頼だけを中止します。元の会話は続きます。")}</p> : <>
      {item.excerpt && <pre dir="auto">{item.excerpt}</pre>}
      {item.truncated && <small>{translate("長い結果のため、先頭のみ表示しています。")}</small>}
      <small>{item.excerpt ? translate("表示した抜粋と実行状況をこの会話のモデルに共有します。") : translate("実行状況と識別用 ID だけを共有します。")}</small>
    </>}
  </>;
}
