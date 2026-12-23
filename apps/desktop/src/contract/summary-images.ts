import type { GenerationPlan } from "./generation-models";
import type { Shot } from "./media";

export type SummaryImageReview={
  revision:string;
  candidates:Pick<Shot,"id"|"created"|"offsetMs"|"version">[];
  eligible:number;
  captions:number;
  vision:GenerationPlan;
  summary:GenerationPlan;
};

export type SummaryImageSelection={revision:string;included:string[]};
export type SummaryImageCoverage={total:number;described:number;failed:number;timedOut:number};
