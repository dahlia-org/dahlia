import { createContext, useContext, useLayoutEffect, useRef } from "react";
import type { ChatTarget, Thread } from "../../contract/assistant";
import type { DraftDirectory } from "./draft-directory";

export type ThreadShelf={
  target:ChatTarget; threads:Thread[]; agentThread?:string; selected?:Thread; disabled:boolean; error?:string; drafts:DraftDirectory;
  open:(thread:string,position?:number)=>void;
};

export function agentHome({target,threads,agentThread,selected,drafts}:Pick<ThreadShelf,"target"|"threads"|"agentThread"|"selected"|"drafts">) {
  if (target.scope!=="agent") return;
  const dialogue=threads.find(row=>row.id===agentThread);
  return {dialogue,otherSelected:selected ? selected.id!==dialogue?.id : drafts.items.some(row=>row.thread===drafts.current)};
}

export const ShelfPublisher=createContext<(shelf?:ThreadShelf)=>void>(()=>{});

export function useThreadShelf({target:{id,scope},threads,agentThread,selected,disabled,error,open,drafts}:ThreadShelf) {
  const publish=useContext(ShelfPublisher);
  const visit=useRef(open);
  useLayoutEffect(()=>{visit.current=open;},[open]);
  useLayoutEffect(()=>{
    publish({target:{id,scope},threads,agentThread,selected,disabled,error,drafts,open:(...args)=>visit.current(...args)});
    return ()=>publish(undefined);
  },[publish,id,scope,threads,agentThread,selected,disabled,error,drafts]);
}
