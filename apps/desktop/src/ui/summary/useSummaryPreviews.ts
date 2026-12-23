import { useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import type { SummaryImageReview } from "../../contract/summary-images";

type PreviewAPI=Pick<Client,"previewSummaryImage">;
type Previews=Record<string,string | null | undefined>;

export function useSummaryPreviews(api:PreviewAPI,id:string,{revision,candidates}:SummaryImageReview) {
  const [previews,setPreviews]=useState<Previews>({});
  useEffect(()=>{
    let active=true;
    const queue=candidates.values();
    async function load() {
      for (const {id:shot} of queue) {
        if (!active) return;
        let source:string|null=null;
        try {
          const jpeg=await api.previewSummaryImage({id,shot,revision});
          if (!active) return;
          const image=new Image();
          image.src=`data:image/jpeg;base64,${jpeg}`;
          await image.decode();
          source=image.src;
        } catch { source=null; }
        if (active) setPreviews(previous=>({...previous,[shot]:source}));
      }
    }
    void load();
    void load();
    return ()=>{active=false;};
  },[api,id,revision,candidates]);
  return previews;
}
