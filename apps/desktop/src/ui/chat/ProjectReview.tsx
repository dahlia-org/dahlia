import type { ProjectReview } from "../../contract/tool-review";
import { language, translate } from "../language";

export function projectReviewTitle(review:ProjectReview) {
  if (review.action==="assign") return translate("会議の所属を変更");
  return review.action==="create" ? translate("プロジェクトを作成") : translate("プロジェクトを変更");
}

function Value({value}:{value:ProjectReview["after"]}) {
  if (Array.isArray(value)) return <div className="project-value">
    {value.length ? value.map((name,index)=><bdi key={index}>{name}</bdi>) : translate("所属なし")}
  </div>;
  return <div className="project-value">
    <strong><bdi>{value.name}</bdi></strong>
    <small>{translate("プロジェクトの説明")}</small><bdi>{value.instructions || translate("未設定")}</bdi>
  </div>;
}

export function ProjectDetails({review}:{review:ProjectReview}) {
  return <>
    {review.action==="assign" && <><strong><bdi>{review.meeting}</bdi></strong><time> · {new Date(review.created).toLocaleString(language())}</time></>}
    <div className="project-changes">
      {review.before && <div><small>{translate("変更前")}</small><Value value={review.before}/></div>}
      <div><small>{translate("変更後")}</small><Value value={review.after}/></div>
    </div>
    {review.action!=="assign" && review.before?.instructions!==review.after.instructions && !!(review.before?.instructions || review.after.instructions) &&
      <p className="review-disclosure">{translate("この指示は、所属するすべての会議の要約やチャットに使われます。")}</p>}
  </>;
}
