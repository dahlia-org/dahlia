import { useEffect, useEffectEvent, useRef, useState } from "react";
import type { AgentDestination, SettingsDestination, SettingsPage } from "../contract/setting-navigation";
import type { WorkspaceNavigation } from "./workspace-navigation";

type Request = {destination:SettingsDestination; opener?:HTMLElement; resolve:(opened:boolean)=>void};
type Selection = Exclude<SettingsDestination,{page:"agent"}> & {guide?:boolean};

export function requestSetting(changes:EventTarget,destination:SettingsDestination,opener?:HTMLElement) {
  return new Promise<boolean>(resolve=>{
    const event = new CustomEvent<Request>("revealSetting",{cancelable:true,detail:{destination,opener,resolve}});
    if (changes.dispatchEvent(event)) resolve(false);
  });
}

export function useSettingRoute(changes:EventTarget, navigation:WorkspaceNavigation) {
  const [settings,select] = useState<Selection>();
  const [editAgent,edit] = useState<AgentDestination | {agent:string}>();
  const {place,dock}=navigation;
  useEffect(()=>{
    if (editAgent && (place.page!=="ai" || place.agent!==editAgent.agent)) edit(undefined);
  },[place,editAgent]);
  const routing = useRef(false);
  const reveal = useEffectEvent(async (destination:SettingsDestination,opener?:HTMLElement)=>{
    if (routing.current || document.body.inert || !navigation.state) return false;
    // Connector setup can open over its own editor without discarding the automation draft.
    const dialogs=document.querySelectorAll("dialog[open]:not(.settings-dialog)");
    if (Array.from(dialogs).some(dialog=>!dialog.contains(opener ?? null)) || settings && destination.page==="agent") return false;
    if (destination.page!=="agent") {
      select(destination);
      return true;
    }
    routing.current = true;
    try {
      const {agent,thread} = destination;
      if (!await navigation.visit({page:"ai",agent,thread},false,undefined,"reclaim")) return false;
      edit(destination);
      return true;
    } finally { routing.current = false; }
  });
  useEffect(()=>{
    function handle(event:Event) {
      event.preventDefault();
      const {destination,opener,resolve} = (event as CustomEvent<Request>).detail;
      void reveal(destination,opener).then(resolve,()=>resolve(false));
    }
    changes.addEventListener("revealSetting",handle);
    return ()=>changes.removeEventListener("revealSetting",handle);
  },[changes]);
  async function showAgentSettings(agent:string) {
    const current=place.page==="ai" && place.agent===agent && dock?.kind==="agent";
    if (current || await navigation.visit({page:"ai",agent},false,undefined,"preserve")) edit({agent});
  }
  return {settings,showAgentSettings,showSettings:(page?:SettingsPage,focus?:string)=>select(page && {page,focus}),showSetup:()=>select({page:"recording",guide:true}),
    editAgent,handled:()=>edit(undefined)};
}
