import { useEffect, useEffectEvent, useState } from "react";
import type { Client } from "../../contract/api";
import { requestError, translate } from "../language";
import type { WorkspaceNavigation } from "../workspace-navigation";

export function useAgentLink(api:Pick<Client,"takeAgentChat">,changes:EventTarget,navigation:WorkspaceNavigation,
  settings:boolean,report:(message:string)=>void) {
  const [pending,setPending]=useState<string>();
  const ready=!!navigation.state;
  const receive=useEffectEvent(async ()=>{
    try {
      const id=await api.takeAgentChat({});
      if (id) setPending(id);
    } catch (reason) { report(requestError(reason)); }
  });
  useEffect(()=>{
    if (!ready) return;
    changes.addEventListener("agentChatPending",receive);
    void receive();
    return ()=>changes.removeEventListener("agentChatPending",receive);
  },[changes,ready]);
  const open=useEffectEvent((agent:string)=>{
    if (settings || document.body.inert || document.querySelector("dialog[open]")) {
      report(translate("ダイアログを閉じてから再度お試しください。"));
      return;
    }
    void navigation.visit({page:"ai",agent});
  });
  useEffect(()=>{
    if (!pending || !ready || navigation.detail.switching) return;
    setPending(undefined);
    open(pending);
  },[pending,ready,navigation.detail.switching]);
}
