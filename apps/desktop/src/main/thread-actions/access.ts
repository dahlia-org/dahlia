import type { ToolAccess } from "../../contract/provider";
import type { ThreadReview, ThreadReviewRoute } from "../../contract/thread-review";
import type { Store } from "../../storage/store";
import { validCall, type Args, type tool } from "../tool-input";
import { declinedAction, type ToolReviews } from "../tool-reviews";
import { directoryPage, list, read, readPage, search } from "./history";

type Context={
  store:Pick<Store,"assistant">; thread:string; attempt:string; signal:AbortSignal; reviews:ToolReviews;
  waiting:()=>string[]; beforeSend:()=>void;
};
type Proposal={review:ThreadReview;apply:()=>object | Promise<object>};
type ManualAccess={
  definitions:ReturnType<typeof tool>[];
  propose:(name:string,args:Args,check:()=>void)=>Proposal;
  receive:(destination:string,run:string)=>void;
};

function receiptTracker(receive:ManualAccess["receive"]) {
  const partial=new Map<string,number>();
  return (review:ThreadReview)=>{
    if (review.action!=="read") return;
    for (const message of review.messages) {
      if (message.threadOrigin!=="answer" || !message.run) continue;
      if (message.offset && partial.get(message.run)!==message.offset) continue;
      if (message.truncated) partial.set(message.run,(message.offset ?? 0)+Array.from(message.body).length);
      else receive(review.item.id,message.run);
    }
  };
}

export function threadAccess(context:Context,access:{manual:ManualAccess}|{route:()=>ThreadReviewRoute}) {
  const {thread,attempt,store,signal,reviews}=context;
  const source={directory:store.assistant.directory,thread,signal,waiting:context.waiting};
  const manual="manual" in access ? access.manual : undefined;
  const definitions=[list,search,read,...manual?.definitions ?? []];
  const receive=manual && receiptTracker(manual.receive);
  const denied=new Set<string>();
  let calls=0,active=false;
  function check() {
    signal.throwIfAborted();
    context.beforeSend();
    source.directory.requireCaller(thread,attempt);
  }
  const tools:ToolAccess={definitions,async execute(name,args){
    if (active || calls>=24 || denied.has(name) || !validCall(definitions,name,args)) throw new Error("Thread operation unavailable");
    check();
    calls++;
    active=true;
    try {
      const proposal=name===read.name ? readPage(source,args) : name===list.name || name===search.name ?
        await directoryPage(source,name,args) : manual?.propose(name,args,check);
      if (!proposal) throw new Error("Thread operation unavailable");
      check();
      const route="route" in access ? access.route() : undefined;
      const allow=await reviews.ask(route ? {...proposal.review,route} : proposal.review);
      check();
      if (!allow) {
        denied.add(name);
        return JSON.stringify(declinedAction());
      }
      const result=await proposal.apply();
      check();
      if ("route" in access && !Bun.deepEquals(route,access.route(),true)) throw new Error("Thread route changed. Confirm again.");
      receive?.(proposal.review);
      return JSON.stringify({success:true,...result});
    } finally { active=false; }
  }};
  return {tools,used:()=>calls>0};
}
