import { createContext, useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import { chatKey } from "../../contract/chat-queue";
import type { ChatLocation } from "../../contract/chat-window";
import { latestRequest, observeWorkspace } from "../workspace-changes";

type Placement={
  standalone?:boolean;
  detached:(location:ChatLocation)=>boolean;
  open:(location:ChatLocation)=>void;
  reclaim:(location:ChatLocation)=>void;
};

export const ChatPlacement=createContext<Placement|undefined>(undefined);

export function useWindowPlacement(api:Pick<Client,"chatWindows"|"openChatWindow"|"reclaimChat">,changes:EventTarget,fail:(reason:string)=>void) {
  const [keys,update]=useState(new Set<string>());
  useEffect(()=>{
    const request=latestRequest();
    const load=()=>request.run(()=>api.chatWindows({}),list=>update(new Set(list.map(chatKey))),reason=>fail(String(reason)));
    const stop=observeWorkspace(changes,event=>{if (event.kind==="chatWindows") void load();});
    void load();
    return ()=>{stop();request.cancel();};
  },[api,changes]);
  return {
    detached:(location:ChatLocation)=>keys.has(chatKey(location)),
    open:(location:ChatLocation)=>{void api.openChatWindow(location).catch(reason=>fail(String(reason)));},
    reclaim:(location:ChatLocation)=>{void api.reclaimChat(location).catch(reason=>fail(String(reason)));},
  };
}
