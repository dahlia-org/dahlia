import type { ProjectReview } from "../../contract/tool-review";
import { projectLabel, language, translate } from "../language-core";

function Value({value}:{value:ProjectReview["after"]}) {
  if (typeof value==="string" || value===null) return <div class="project-value"><bdi>{projectLabel(value)}</bdi></div>;
  return <div class="project-value">
    <strong><bdi>{value.name}</bdi></strong>
    <small>{translate("プロジェクトの説明")}</small><bdi>{value.instructions || translate("未設定")}</bdi>
  </div>;
}

export function ProjectDetails({review}:{review:ProjectReview}) {
  return <>
    {review.action==="assign" && <><strong><bdi>{review.meeting}</bdi></strong><time> · {new Date(review.created).toLocaleString(language())}</time></>}
    <div class="project-changes">
      {review.before !== undefined && <div><small>{translate("変更前")}</small><Value value={review.before}/></div>}
      <div><small>{translate("変更後")}</small><Value value={review.after}/></div>
    </div>
    {review.action!=="assign" && review.before?.instructions!==review.after.instructions && !!(review.before?.instructions || review.after.instructions) &&
      <p class="review-disclosure">{translate("この指示は、所属するすべての会議の要約やチャットに使われます。")}</p>}
  </>;
}
