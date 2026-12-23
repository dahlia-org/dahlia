import { useState } from "react";
import { translate } from "../language";

export function useReplyDraft(key:string) {
  const [prompt,setPrompt]=useState(()=>{
    try { return sessionStorage.getItem(key) ?? ""; } catch { return ""; }
  });
  const [draftError,setError]=useState("");
  function edit(value:string) {
    setPrompt(value);
    try {
      if (value) sessionStorage.setItem(key,value);
      else sessionStorage.removeItem(key);
      setError("");
    } catch { setError(translate("下書きを一時保存できません。画面を離れる前にコピーしてください。")); }
  }
  return {prompt,edit,draftError};
}
