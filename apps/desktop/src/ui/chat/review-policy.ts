import type { Model, ModelChoice } from "../../contract/provider";
import type { ReviewFallback, ToolReview } from "../../contract/tool-review";
import { resolveDestination } from "../reasoning";
import { unitySetting } from "./setting-values";

export const fallbackNotice = {
  tooLarge:"AI の審査上限を超えています。操作の全文を確認してください。",
  unavailable:"AI 審査を利用できません。今回の操作を確認してください。",
  unconfigured:"AI 審査モデルが未選択のため、操作ごとに確認します。",
} as const satisfies Record<ReviewFallback,string>;

export function unresolvedReview(request:ToolReview,catalog?:Model[],noticeModel?:ModelChoice) {
  const destinations:ModelChoice[]=[];
  if (noticeModel) destinations.push(noticeModel);
  if (request.kind==="schedule" && request.action!=="delete" && request.action!=="pause") {
    if (request.automatic) destinations.push(request.automatic);
  }
  if (request.kind==="settings") for (const {id,after} of request.changes) {
    const choice=unitySetting(id,after);
    if (choice) destinations.push(choice);
  }
  if (request.kind==="workers" && "destination" in request) destinations.push(request.destination);
  if (request.kind==="delegation" && request.action==="launch") destinations.push(request.destination,request.recipient);
  if (request.kind==="threads" && "model" in request) {
    destinations.push(request.model);
    if (request.action==="send" && request.recipient) destinations.push(request.recipient);
  }
  return destinations.some(choice=>!resolveDestination(choice,catalog));
}
