import { useEffect, useState } from "react";
import { translate } from "./language";

export function useCopyFeedback(write:()=>Promise<void>) {
  const [status,setStatus]=useState<"ready"|"writing"|"copied"|"failed">("ready");
  useEffect(()=>{
    if (status!=="copied") return;
    const timer=setTimeout(()=>setStatus("ready"),1800);
    return ()=>clearTimeout(timer);
  },[status]);
  async function copy() {
    if (status==="writing") return;
    setStatus("writing");
    try { await write(); setStatus("copied"); }
    catch { setStatus("failed"); }
  }
  const feedback=status==="copied" ? translate("コピーしました") : status==="failed" ? translate("コピーできませんでした。再試行") : "";
  return {status,feedback,copy};
}
