import { useEffect, useReducer, useRef, useState } from "react";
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

export function useAutosave(api:Pick<RequestClient<PreferenceRequests>,"configure">) {
  const [{draft,status},dispatch] = useReducer(autosave,{status:{kind:"idle"}});
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const saves = useRef(0);
  const [exit,setExit] = useState<{then:()=>void; blocked:boolean}>();
  const [slow,setSlow] = useState(false);

  function flush() {
    clearTimeout(timer.current);
    timer.current = undefined;
    const field = invalidSetting();
    dispatch({type:"send",invalid:field ? describe(field) : undefined});
  }
  function schedule(delay:number) {
    clearTimeout(timer.current);
    timer.current = setTimeout(flush,delay);
  }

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
      dispatch({type:"saved"});
      if (!timer.current) schedule(0);
    },reason=>dispatch({type:"failed",error:requestError(reason)}));
  },[status]);

  useEffect(()=>{
    setSlow(false);
    if (status.kind!=="saving") return;
    const delay = setTimeout(()=>setSlow(true),slowSave);
    return ()=>clearTimeout(delay);
  },[status.kind]);

  useEffect(()=>{
    if (!exit || exit.blocked) return;
    if (draft?.conflicts.length || status.kind==="failed" || status.kind==="pending" && status.invalid) setExit({...exit,blocked:true});
    else if (status.kind==="idle") {
      setExit(undefined);
      exit.then();
    }
  },[exit,status,draft]);

  return {
    draft, status, slow, dirty:unsaved(draft), blocked:!!exit?.blocked,
    notice:status.kind==="failed" ? status.error : status.kind==="pending" ? status.invalid : undefined,
    saves:()=>saves.current,
    received:(preferences:Preferences)=>dispatch({type:"received",preferences}),
    applied:(change:(saved:Preferences)=>Preferences)=>dispatch({type:"applied",change}),
    update(patch:Partial<Preferences>) {
      dispatch({type:"edit",change:value=>updateDraft(value,patch)});
      schedule(typingDelay);
    },
    resolve(keepEdits:boolean) {
      dispatch({type:"resolve",keepEdits});
      schedule(0);
    },
    flush,
    leave(then:()=>void) {
      flush();
      setExit({then,blocked:false});
    },
    stay:()=>setExit(undefined),
    abandon() {
      setExit(undefined);
      dispatch({type:"discard"});
      exit?.then();
    },
  };
}

export type Autosaver = ReturnType<typeof useAutosave>;
