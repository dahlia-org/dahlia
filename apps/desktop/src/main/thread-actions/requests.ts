import type { ThreadReview } from "../../contract/thread-review";
import { threadRunActive } from "../../contract/thread-runs";
import type { Store } from "../../storage/store";
import { validatePrompt } from "../../storage/task-replies";
import { clientRequestId, position, requestId, string, text, tool, type Args } from "../tool-input";
import type { ToolReviews } from "../tool-reviews";
import type { WorkerWaits } from "../worker-waits";
import type { ThreadDispatch } from "./dispatch";

export type RequestContext={
  store:Pick<Store,"assistant"|"threadRuns">; thread:string; attempt:string; signal:AbortSignal; reviews:ToolReviews;
  waiting:()=>string[]; waits:WorkerWaits; dispatch:ThreadDispatch;
};

export const titleField={...text,maxLength:140};
const message={...text,maxLength:32000};
const address={thread_id:text,run_id:text};
export const launch=tool("thread_launch","Propose a new top-level personal chat. Omit message for an empty chat. A message starts a run without history or automatic return. Only user-confirmed chat reads are available. Use thread_read or thread_wait for results. Reuse client_request_id on retry.",{
  title:titleField,message,client_request_id:requestId,
},["client_request_id"]);
const send=tool("thread_send","Send to another personal or meeting chat with confirmation. It can use its own saved history and user-confirmed chat reads. Auto steers only your own running request; otherwise queues. Results return when idle. Reuse client_request_id on retry.",{
  thread_id:text,message,mode:{...text,enum:["auto","steer","queue"]},client_request_id:requestId,
},["thread_id","message","client_request_id"]);
const wait=tool("thread_wait","Wait up to 60 seconds for one run requested by this chat. Without run_id, prefer the oldest finished result awaiting delivery, otherwise the latest request. Reading a finished result consumes only its notification. Do not poll.",{
  ...address,timeout_ms:{type:"integer",minimum:1,maximum:60000},
},["thread_id"]);
const interrupt=tool("thread_interrupt","Stop one unfinished request from this chat, or all of this chat's outstanding requests at the destination if run_id is omitted. Never stops a user turn.",address,["thread_id"]);
export const runTools=[send,wait,interrupt];

export function validTitle(value:unknown) {
  const title=string(value).trim();
  if (!title || title.length>140 || /[\p{Cc}\p{Bidi_Control}]/u.test(title)) throw new Error("Invalid title");
  return title;
}

function proposeSend({store,thread:parent,attempt,waiting,dispatch}:RequestContext,args:Args,create:boolean) {
  const request=clientRequestId(args.client_request_id);
  const prompt=string(args.message).trim();
  validatePrompt(prompt);
  const recipient=dispatch.selection(parent).model;
  const base={parent,attempt,request,prompt,recipient};
  if (create) {
    const title=validTitle(args.title===undefined ? Array.from(prompt.split("\n")[0]!).slice(0,60).join("") : args.title);
    const model=dispatch.defaults();
    const connection=dispatch.connection(model,recipient);
    if (!model.provider || !model.model) throw new Error("チャット入力欄で既定モデルを選択してください。");
    const review:ThreadReview={kind:"threads",action:"launch",title,prompt,model};
    return {review,apply(){
      if (dispatch.connection(model,recipient)!==connection || !Bun.deepEquals(model,dispatch.defaults(),true)) throw new Error("Thread destination changed");
      return dispatch.submit({...base,connection,model,route:{title}});
    }};
  }
  const destination=string(args.thread_id);
  const mode=args.mode===undefined ? "auto" : string(args.mode);
  if (mode!=="auto" && mode!=="steer" && mode!=="queue") throw new Error("Invalid mode");
  const snapshot=()=>{
    const item=store.assistant.directory.describe(parent,waiting(),destination);
    const {target,model}=dispatch.selection(destination);
    const through=store.assistant.chatPosition(target,destination) ?? 0;
    const steer=mode!=="queue" ? dispatch.steerable(parent,destination) : undefined;
    const returns=!steer || store.threadRuns.read(parent,destination,steer).delivery==="pending";
    const digest=steer ? undefined : store.threadRuns.snapshot(destination,through).digest;
    return {item,model,through,digest,steer,returns,recipient:dispatch.selection(parent).model,connection:dispatch.connection(model,recipient)};
  };
  const selected=snapshot();
  const {item,model,through,steer}=selected;
  if (mode==="steer" && !steer) throw new Error("Cannot steer this run");
  const review:ThreadReview={kind:"threads",action:"send",item,prompt,model,recipient:selected.returns ? recipient : undefined,steer:!!steer};
  return {review,apply(){
    if (!Bun.deepEquals(selected,snapshot(),true)) throw new Error("Thread changed. Confirm again.");
    return dispatch.submit({...base,connection:selected.connection,model,route:{destination,mode,through}},steer);
  }};
}

export function runProposal(context:RequestContext,name:string,args:Args,check:()=>void) {
  if (name===send.name || name===launch.name) return proposeSend(context,args,name===launch.name);
  const {store,thread:parent,dispatch,waiting,waits,reviews,signal}=context;
  const queue=store.threadRuns;
  const destination=string(args.thread_id);
  const id=args.run_id===undefined ? undefined : string(args.run_id);
  const describe=()=>store.assistant.directory.describe(parent,waiting(),destination);
  const item=describe();
  if (name===interrupt.name) {
    const runs=queue.cancellable(parent,destination,id);
    if (!runs.length) throw new Error("No matching active request");
    const review:ThreadReview={kind:"threads",action:"interrupt",item,runs};
    return {review,apply(){
      if (!Bun.deepEquals(item,describe(),true) || !Bun.deepEquals(runs,queue.cancellable(parent,destination,id),true)) {
        throw new Error("Thread changed. Confirm again.");
      }
      for (const run of runs) dispatch.stop(parent,destination,run.id);
      return {thread_id:destination,cancelled:runs.map(run=>run.id)};
    }};
  }
  const run=queue.forWait(parent,destination,id);
  const timeout=position(args.timeout_ms===undefined ? 30000 : args.timeout_ms);
  if (!timeout || timeout>60000) throw new Error("Invalid timeout");
  const review:ThreadReview={kind:"threads",action:"wait",item,run,timeout};
  return {review,async apply(){
    const read=()=>{
      check();
      const current=describe();
      if (current.title!==item.title || current.owner!==item.owner) throw new Error("Thread changed. Confirm again.");
      return queue.read(parent,destination,run.id);
    };
    const {reason,item:result}=await waits.observe({read,timeout,signal,reviews,active:threadRunActive,blocked:()=>dispatch.blocked(run.id)});
    check();
    const finished=!threadRunActive(result);
    if (finished) dispatch.receive(parent,destination,run.id);
    const tool=dispatch.waitingTool(run.id);
    if (tool) return {thread_id:destination,run_id:run.id,status:"waitingForUser",tool,
      next:"End your turn. The user must decide in Dahlia. Do not poll or re-send."};
    return {thread_id:destination,run_id:run.id,status:result.status,excerpt:result.excerpt ?? undefined,truncated:result.truncated,
      timed_out:reason==="timeout",stopped:reason==="stopped",deferred:reason==="deferred",
      next:finished ? undefined : "End your turn. Do not poll or re-send. The request continues in its chat."};
  }};
}
