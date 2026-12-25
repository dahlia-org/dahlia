import type { AIPreferences } from "../contract/ai-preferences";
import type { AssistantRequests } from "../contract/assistant";
import { imagePlan, summaryPlan, validSummaryChoice, withSummaryModel } from "../contract/generation-models";
import type { AssistantProvider, ModelChoice } from "../contract/provider";
import type { Handlers } from "../contract/request";
import type { SummaryImageReview, SummaryImageSelection } from "../contract/summary-images";
import type { Media } from "../platform/media";
import type { Store } from "../storage/store";

const candidateLimit=8;
type ReviewRequests=Pick<AssistantRequests,"reviewSummaryImages"|"previewSummaryImage">;

export function summaryImageRequests(store: Pick<Store,"preferences"|"imageBytes"|"library"|"shots">, provider:Pick<AssistantProvider,"accountRevision">, media:Pick<Media,"preview">, materializeMeeting:(id:string)=>void):Handlers<ReviewRequests> {
  const review=(id:string,model?:ModelChoice)=>{
    if (model!==undefined && !validSummaryChoice(model)) throw new Error("要約のモデルを選び直してください。");
    return reviewSummaryImages(store,id,withSummaryModel(store.preferences.read(),model),provider.accountRevision);
  };
  return {
    reviewSummaryImages:({id,model})=>{
      materializeMeeting(id);
      return review(id,model);
    },
    previewSummaryImage:async({id,shot,revision,model})=>{
      const validate=()=>selectedSummaryImages(review(id,model),{revision,included:[shot]});
      validate();
      const jpeg=await media.preview(store.imageBytes(id,shot),AbortSignal.timeout(10_000));
      validate();
      return jpeg;
    },
  };
}

export function reviewSummaryImages(store:Pick<Store,"library"|"shots">,id:string,settings:AIPreferences,accountRevision?:number):SummaryImageReview {
  if (store.library.metadata(id).trashed) throw new Error("会議はゴミ箱にあります。");
  const visible=store.shots(id).filter(shot=>!shot.hidden).reverse();
  const missing=visible.filter(shot=>!shot.caption?.trim());
  const pool=missing.length<=candidateLimit ? missing : Array.from({length:candidateLimit},(_,index)=>
    missing[Math.round(index*(missing.length-1)/(candidateLimit-1))]!);
  const candidates=settings.summaryImages ? pool.map(({id,created,offsetMs,version})=>({id,created,offsetMs,version})) : [];
  const vision=imagePlan(settings);
  const summary=summaryPlan(settings);
  const state=JSON.stringify([id,accountRevision,settings.summaryImages,vision,summary,
    visible.map(({processing,analysis,...shot})=>shot)]);
  const revision=new Bun.CryptoHasher("sha256").update(state).digest("hex");
  return {revision,candidates,eligible:missing.length,captions:visible.length-missing.length,vision,summary};
}

export function selectedSummaryImages(review:SummaryImageReview,selection?:SummaryImageSelection) {
  if (selection===undefined) return review.candidates;
  if (selection?.revision!==review.revision || !Array.isArray(selection.included) || selection.included.length>review.candidates.length) {
    throw new Error("画像または送信先が変更されました。もう一度確認してください。");
  }
  const selected=review.candidates.filter(shot=>selection.included.includes(shot.id));
  if (selected.length!==selection.included.length) throw new Error("送信する画像を選び直してください。");
  return selected;
}
