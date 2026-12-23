import { requestError, translate } from "./language";
import { useEffect, useRef, useState } from "react";
import type { Client } from "../contract/api";
import { canvasData } from "../contract/canvas";

type Surface = Window & {dahliaCanvas?: {apply(input:{source:string;reset:boolean}):Promise<void>}};

type Props = {api:Pick<Client,"openViewLink">; source:string; standalone?:boolean};

export function Canvas({api,source,standalone}:Props) {
  const [error,setError] = useState("");
  const [attempt,retry] = useState(0);
  const [surface,setSurface] = useState<Surface>();
  const applied = useRef<Surface>(undefined);
  const pending = useRef(Promise.resolve());
  useEffect(()=>{
    if (!surface) return;
    function open(event:MouseEvent) {
      const link=(event.target as Element | null)?.closest?.("a");
      if (!link) return;
      event.preventDefault();
      event.stopPropagation();
      const href=link.getAttribute("href") ?? link.getAttributeNS("http://www.w3.org/1999/xlink","href");
      if (href && /^https?:\/\//i.test(href)) void api.openViewLink({href}).catch(reason=>setError(requestError(reason)));
    }
    const document=surface.document;
    document.addEventListener("click",open,true);
    return ()=>document.removeEventListener("click",open,true);
  },[surface,api]);
  useEffect(()=>{
    if (!surface) return;
    let cancelled=false;
    setError("");
    pending.current=pending.current.then(async()=>{
      if (cancelled) return;
      if (!surface.dahliaCanvas) throw new Error(translate("Canvas を読み込めません。"));
      canvasData(source);
      await surface.dahliaCanvas.apply({source,reset:surface!==applied.current});
      if (!surface.document.querySelector(".kumu-canvas-heading")) throw new Error(translate("Canvas を読み込めません。"));
      applied.current=surface;
    }).catch(()=>{
      applied.current=undefined;
      if (!cancelled) setError(translate("Canvas を読み込めません。"));
    });
    return ()=>{cancelled=true;};
  },[surface,source]);
  return <>{error && <p role="alert">{error} <button onClick={()=>{setSurface(undefined);retry(attempt+1);}}>{translate("再試行")}</button></p>}
    <iframe key={attempt} className="canvas-viewer" aria-label="Canvas" hidden={!!error}
    src="./canvas/canvas-surface.html" onLoad={event=>{
      const frame=event.currentTarget;
      if (standalone && frame.contentDocument) frame.contentDocument.documentElement.classList.add("standalone");
      setSurface(frame.contentWindow as Surface);
    }}/></>;
}
