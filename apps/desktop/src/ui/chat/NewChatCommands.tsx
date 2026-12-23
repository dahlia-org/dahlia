import { createContext, useContext, useEffect, useEffectEvent, useLayoutEffect, useRef, type ReactNode, type RefObject } from "react";
import { newDraftAddress } from "../../contract/chat-draft";

type OpenDraft = (address:string)=>void;
type Route = {start?:()=>void; focus?:string};
const CurrentRoute=createContext<RefObject<Route> | null>(null);

function createDraft(route:RefObject<Route> | null,open:OpenDraft) {
  const address=newDraftAddress();
  if (route) route.current.focus=address;
  open(address);
}

type Props={changes:EventTarget; personal?:OpenDraft; children:ReactNode};

export function NewChatCommands({changes,personal,children}:Props) {
  const route=useRef<Route>({});
  const start=useEffectEvent(()=>{
    if (document.body.inert || document.querySelector("dialog[open]")) return;
    if (route.current.start) route.current.start();
    else if (personal) createDraft(route,personal);
  });
  useEffect(()=>{
    let composing=false;
    const begin=()=>{composing=true;};
    const end=()=>{composing=false;};
    const command=()=>{if (!composing) start();};
    function shortcut(event:KeyboardEvent) {
      if (!event.metaKey || !event.shiftKey || event.altKey || event.ctrlKey || event.key.toLowerCase()!=="n" ||
        event.defaultPrevented || event.repeat || event.isComposing || event.keyCode===229) return;
      event.preventDefault();
      command();
    }
    changes.addEventListener("newChat",command);
    window.addEventListener("keydown",shortcut);
    window.addEventListener("compositionstart",begin);
    window.addEventListener("compositionend",end);
    window.addEventListener("blur",end);
    return ()=>{
      changes.removeEventListener("newChat",command);
      window.removeEventListener("keydown",shortcut);
      window.removeEventListener("compositionstart",begin);
      window.removeEventListener("compositionend",end);
      window.removeEventListener("blur",end);
    };
  },[changes]);
  return <CurrentRoute.Provider value={route}>{children}</CurrentRoute.Provider>;
}

export function useNewDraft(open:OpenDraft) {
  const route=useContext(CurrentRoute);
  return ()=>createDraft(route,open);
}

export function useNewChatTarget(open:OpenDraft,disabled:boolean,focusEmpty?:()=>void) {
  const route=useContext(CurrentRoute);
  const create=useNewDraft(open);
  const start=()=>{
    if (disabled) return;
    if (focusEmpty) focusEmpty();
    else create();
  };
  useLayoutEffect(()=>{
    if (!route) return;
    route.current.start=start;
    return ()=>{if (route.current.start===start) route.current.start=undefined;};
  });
  return start;
}

export function useNewDraftFocus(address:string|undefined,field:RefObject<HTMLTextAreaElement|null>,ready:boolean) {
  const route=useContext(CurrentRoute);
  useLayoutEffect(()=>{
    if (!route || !address || route.current.focus!==address || !ready || !field.current || field.current.disabled) return;
    route.current.focus=undefined;
    if (!document.querySelector("dialog[open]")) field.current.focus();
  },[route,address,field,ready]);
}
