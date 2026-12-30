import type { Completion } from "../../src/contract/provider";
import { Assistant } from "../../src/main/assistant";
import { MeetingErrors } from "../../src/main/meeting-errors";
import type { Store } from "../../src/storage/store";
import { configureModel, automaticModel } from "./assistant";

export const choice={provider:"test",model:"special"};

export function pendingTurn(store:Store,connectionId:string|null="test-connection") {
  configureModel(store);
  const reply=Promise.withResolvers<string>();
  const requests:Completion[]=[];
  const queue=new Set<string>();
  let available=true;
  let notifications=0;
  const provider={accountRevision:1,connectionId:connectionId ?? undefined,models:async()=>[choice,automaticModel.unattended.choice],complete:async (request:Completion,signal:AbortSignal)=>{
    request.beforeSend?.();
    requests.push(request);
    signal.addEventListener("abort",()=>reply.reject(new Error("Aborted")),{once:true});
    return reply.promise;
  }};
  const service=new Assistant(store,provider,()=>{}, {errors:new MeetingErrors(()=>{}),media:{preview:async()=>""},
    pendingThreads:()=>queue,agentTurnAvailable:()=>available,agentReviewRequested:()=>notifications++});
  return {service,provider,api:service.requests(()=>{}),requests,queue,reply,notifications:()=>notifications,
    available:(value:boolean)=>{available=value;service.agentTurns.recheck();}};
}
