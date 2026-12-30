import { useEffect, useState, type ReactNode } from "react";
import { translate } from "../language";
import { renderMermaid } from "./mermaid";

export function SummaryDiagram({source,children}:{source:string;children:ReactNode}) {
  const [png,setPng]=useState<string|null>();
  useEffect(()=>{
    const controller=new AbortController();
    renderMermaid(source,controller.signal).catch(()=>null).then(data=>{
      if (!controller.signal.aborted) setPng(data);
    });
    return ()=>controller.abort();
  },[source]);
  if (png) return <img className="summary-diagram" alt={translate("Mermaid の図")} src={"data:image/png;base64,"+png}/>;
  return <>{png===null && <small>{translate("図を表示できないため、Mermaid のコードを表示しています。")}</small>}{children}</>;
}
