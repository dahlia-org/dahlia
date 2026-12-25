import { useEffect, useLayoutEffect, useReducer, useRef, useState } from "react";
import type { Preferences, PreferenceRequests } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { autosave, unsaved } from "./autosave";
import { updateDraft } from "./preference-draft";

const typingDelay = 600;
const slowSave = 500;

export function invalidSetting() {
  return document.querySelector<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>(
    "dialog.settings[open] :is(input,textarea,select):invalid");
}

function describe(field:HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement) {
  const label = field.closest("label")?.firstChild?.textContent?.trim();
  return label ? translate("{0}：{1}",label,field.validationMessage) : field.validationMessage;
}

export function useAutosave(api:Pick<RequestClient<PreferenceRequests>,"configure"|"settings">, busy:boolean) {
  const [{draft,status,exit},dispatch] = useReducer(autosave,{status:{kind:"idle"}});
  const paused = useRef(busy);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const saves = useRef(0);
  const destination = useRef<(()=>void) | undefined>(undefined);
  const [failure,setFailure] = useState("");
  const [slow,setSlow] = useState(false);

  function flush() {
    clearTimeout(timer.current);
    timer.current = undefined;
    if (paused.current) return;
    const field = invalidSetting();
    dispatch({type:"send",invalid:field ? describe(field) : undefined});
  }
  function schedule(delay:number) {
    clearTimeout(timer.current);
    timer.current = setTimeout(flush,delay);
  }

  // Disabled fieldsets are excluded from form validation until the operation finishes.
  useLayoutEffect(()=>{
    paused.current=busy;
    if (!busy && draft && (unsaved(draft) || exit==="waiting")) schedule(0);
  },[busy]);

  useEffect(()=>{
    function commit(event:Event) {
      const target = event.target instanceof Element ? event.target : null;
      if (!target?.closest("dialog.settings") || event.type==="click" && !target.closest("button")) return;
      schedule(0);
    }
    document.addEventListener("change",commit);
    document.addEventListener("click",commit);
    return ()=>{
      document.removeEventListener("change",commit);
      document.removeEventListener("click",commit);
      clearTimeout(timer.current);
    };
  },[]);

  useEffect(()=>{
    if (status.kind!=="saving") return;
    api.configure({preferences:status.snapshot,baseline:status.baseline}).then(()=>{
      saves.current++;
      setFailure("");
      dispatch({type:"saved"});
      if (!timer.current) schedule(0);
    },async reason=>{
      // A stale write can be rejected before its workspace notification arrives.
      const current=await api.settings({}).catch(()=>undefined);
      if (current) {
        saves.current++;
        dispatch({type:"received",preferences:current.preferences});
      }
      const error=requestError(reason);
      setFailure(error);
      dispatch({type:"failed",error});
    });
  },[status]);

  useEffect(()=>{
    if (!exit && status.kind==="failed" && unsaved(draft) && !timer.current) schedule(0);
  },[status,draft,exit]);

  useEffect(()=>{
    setSlow(false);
    if (status.kind!=="saving") return;
    const delay = setTimeout(()=>setSlow(true),slowSave);
    return ()=>clearTimeout(delay);
  },[status.kind]);

  useEffect(()=>{
    if (exit!=="waiting") return;
    if (busy) {
      dispatch({type:"stay"});
    } else if (status.kind==="idle") {
      dispatch({type:"stay"});
      destination.current?.();
    }
  },[exit,status,busy]);

  return {
    draft, status, slow, dirty:unsaved(draft), blocked:exit==="blocked",
    notice:status.kind==="pending" && status.invalid || failure,
    saves:()=>saves.current,
    received:(preferences:Preferences)=>dispatch({type:"received",preferences}),
    applied:(change:(saved:Preferences)=>Preferences)=>dispatch({type:"applied",change}),
    update(patch:Partial<Preferences>) {
      setFailure("");
      dispatch({type:"edit",change:value=>updateDraft(value,patch)});
      schedule(typingDelay);
    },
    resolve(keepEdits:boolean) {
      dispatch({type:"resolve",keepEdits});
      schedule(0);
    },
    flush,
    leave(then:()=>void) {
      if (exit) return;
      destination.current=then;
      dispatch({type:"leave"});
      flush();
    },
    stay:()=>{dispatch({type:"stay"}); schedule(0);},
    abandon() {
      if (exit!=="blocked") return;
      dispatch({type:"discard"});
      destination.current?.();
    },
  };
}

export type Autosaver = ReturnType<typeof useAutosave>;
