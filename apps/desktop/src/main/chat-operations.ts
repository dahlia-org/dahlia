import type { LiveWork } from "../contract/chat-work";
import type { ToolAccess } from "../contract/provider";
import type { ChatWorkStore } from "../storage/chat-work";
import { operationInput, operationOutcome } from "./operation-summary";

type Progress={attempt:string;work?:LiveWork};

export function trackChatTools(store:ChatWorkStore,thread:string,progress:Progress,tools:ToolAccess,signal:AbortSignal):ToolAccess {
  const names=new Set(tools.definitions.map(item=>item.name));
  function updated(added:number) {
    const {count=0,revision=0}=progress.work ?? {};
    progress.work={count:count+added,revision:revision+1};
  }
  function observe(name:string,args:unknown) {
    try {
      const finish=store.startOperation({thread,attempt:progress.attempt},name,operationInput(name,args));
      if (!finish) return;
      updated(1);
      return (text?:string)=>{
        try {
          const {status,...summary}=signal.aborted ? {status:"interrupted" as const} :
            text===undefined ? {status:"failed" as const} : operationOutcome(name,text);
          if (finish(status,summary)) updated(0);
        } catch { console.warn("Chat operation outcome unavailable"); }
      };
    } catch { console.warn("Chat operation history unavailable"); }
  }
  return {definitions:tools.definitions,execute(name,args) {
    const finish=!signal.aborted && names.has(name) ? observe(name,args) : undefined;
    try {
      const result=tools.execute(name,args);
      if (finish) {
        if (typeof result==="string") finish(result);
        else void result.then(finish,()=>finish());
      }
      return result;
    } catch (error) {
      finish?.();
      throw error;
    }
  }};
}
