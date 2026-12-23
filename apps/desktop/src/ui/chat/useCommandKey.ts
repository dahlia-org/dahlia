import { useEffect, useState } from "react";

export function useCommandKey(enabled:boolean) {
  const [pressed,setPressed]=useState(false);
  useEffect(()=>{
    if (!enabled) return;
    const sync=(event:KeyboardEvent)=>setPressed(event.metaKey);
    const clear=()=>setPressed(false);
    window.addEventListener("keydown",sync,true);
    window.addEventListener("keyup",sync,true);
    window.addEventListener("blur",clear);
    return ()=>{
      window.removeEventListener("keydown",sync,true);
      window.removeEventListener("keyup",sync,true);
      window.removeEventListener("blur",clear);
      clear();
    };
  },[enabled]);
  return enabled && pressed;
}
