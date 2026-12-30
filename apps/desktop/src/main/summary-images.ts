import { summaryImageLink } from "../contract/summary-image-link";
import type { AIPreferences } from "../contract/ai-preferences";
import { withSummaryModel } from "../contract/generation-models";
import { ModelFailure, type ModelChoice } from "../contract/provider";
import type { SummaryImageCoverage, SummaryImageSelection } from "../contract/summary-images";
import type { Media } from "../platform/media";
import type { GenerateContent } from "./generation-models";
import type { Store } from "../storage/store";
import { reviewSummaryImages, selectedSummaryImages } from "./summary-image-review";
import { selectedDescriptions, selectionInstructions } from "./summary-image-selection";

export function summaryImages(store: Pick<Store,"preferences"|"imageBytes"|"library"|"shots">,id:string,settings:AIPreferences,signal:AbortSignal,accountRevision?:number,selection?:SummaryImageSelection,model?:ModelChoice) {
  const review=reviewSummaryImages(store,id,settings,accountRevision);
  const selected=selectedSummaryImages(review,selection);
  const validate=()=>{
    signal.throwIfAborted();
    const current=reviewSummaryImages(store,id,withSummaryModel(store.preferences.read(),model),accountRevision);
    if (current.revision!==review.revision) throw new Error("画像または送信先が変更されました。もう一度確認してください。");
  };
  async function describe(generate:GenerateContent,media:Pick<Media,"preview">,deadline=AbortSignal.timeout(90_000)) {
    if (!selected.length) return {descriptions:[],coverage:undefined};
    const coverage:SummaryImageCoverage={total:selected.length,described:0,failed:0,timedOut:0};
    const descriptions:string[]=[];
    const active=AbortSignal.any([signal,deadline]);
    const distinct=new Map<string,{time:string;id:string}>();
    let analyzed=0;
    try {
      for (const shot of selected) {
        active.throwIfAborted();
        validate();
        const jpeg=await media.preview(store.imageBytes(id,shot.id),active);
        if (distinct.delete(jpeg)) coverage.total--;
        distinct.set(jpeg,{time:new Date(shot.created).toISOString(),id:shot.id});
      }
      const frames=[...distinct.entries()];
      for (let start=0;start<frames.length;start+=4) {
        active.throwIfAborted();
        const group=frames.slice(start,start+4);
        const framesInGroup=group.map(([,frame])=>frame);
        try {
          const {result}=await generate(review.vision,{images:group.map(([jpeg])=>jpeg),deadline,
            system:`${selectionInstructions}\nDescription language: ${settings.language}`,
            prompt:framesInGroup.map(({time},index)=>`${index+1}: ${time}`).join("\n"),
            parse:body=>selectedDescriptions(body,framesInGroup.map(({time,id})=>`${time} · ${summaryImageLink(id)}`))});
          descriptions.push(...result!);
          analyzed+=group.length;
        } catch (error) {
          active.throwIfAborted();
          if (!(error instanceof ModelFailure)) throw error;
          coverage.failed+=group.length;
        }
        validate();
      }
    } catch (error) {
      signal.throwIfAborted();
      if (!deadline.aborted) throw error;
      validate();
      coverage.timedOut=coverage.total-analyzed-coverage.failed;
    }
    coverage.described=descriptions.length;
    return {coverage,descriptions};
  }
  return {validate,describe,count:selected.length};
}
