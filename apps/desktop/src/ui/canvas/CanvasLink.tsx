import { useEffect, useState } from "react";
import { Check, Link2 } from "lucide-react";
import { requestError, translate } from "../language";

export function CanvasLink({copy,compact}:{copy:()=>Promise<void>; compact?:boolean}) {
  const [copied,setCopied]=useState(false);
  const [error,setError]=useState("");
  useEffect(()=>{
    if (!copied) return;
    const timer=setTimeout(()=>setCopied(false),2400);
    return ()=>clearTimeout(timer);
  },[copied]);
  const label=translate("キャンバスのリンクをコピー");
  return <div className="canvas-link">
    <button className="canvas-icon" aria-label={label} data-hint={compact && !copied ? label : undefined}
      onClick={()=>{
        setError("");
        void copy().then(()=>setCopied(true)).catch(reason=>setError(requestError(reason)));
      }}>
      {copied ? <Check aria-hidden/> : <Link2 aria-hidden/>}{!compact && label}
    </button>
    {copied && <span role="status">{translate("リンクをコピーしました。この Mac でのみ開けます。")}</span>}
    {error && <span role="alert">{error}</span>}
  </div>;
}
