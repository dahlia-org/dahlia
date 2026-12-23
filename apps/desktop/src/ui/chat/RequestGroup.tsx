import { useEffect, useId, useState, type ReactNode } from "react";
import { ChevronDown, ChevronLeft, ChevronRight, type LucideIcon } from "lucide-react";
import type { ChatLocation } from "../../contract/chat-window";
import { requestError, translate } from "../language";
import "./thread-activity.css";

type Page<Item>={items:Item[];next?:string};
type Props<Item>={
  title:string; icon:LucideIcon; className?:string; direction:"incoming"|"outgoing"|"history";
  address:ChatLocation; latest:Page<Item> | (()=>Promise<Page<Item>>); active:(item:Item)=>boolean;
  read?:(input:ChatLocation & {before:string})=>Promise<Page<Item>>;
  children:(item:Item)=>ReactNode;
};

export function RequestGroup<Item>({title,icon:Icon,className,direction,address,latest,active,read,children}:Props<Item>) {
  const {id,scope,thread}=address;
  const initial=typeof latest==="function" ? undefined : latest;
  const [open,expand]=useState(()=>direction!=="history" && !!initial && (initial.items.length<=2 || initial.items.some(active)));
  const [pages,move]=useState<string[]>([]);
  const [loaded,show]=useState<Page<Item>>();
  const [error,fail]=useState("");
  const [attempt,retry]=useState(0);
  const region=useId();
  const before=pages.at(-1);
  const page=before ? loaded : initial ?? loaded;
  const next=page?.next;
  const running=page?.items.filter(active).length;
  useEffect(()=>{
    if (!open) {show(undefined);fail("");return;}
    const request=before ? read?.({id,scope,thread,before}) : typeof latest==="function" ? latest() : undefined;
    if (!request) return;
    let current=true;
    request.then(value=>{
      if (current) {show(value);fail("");}
    },reason=>{if (current) fail(requestError(reason));});
    return ()=>{current=false;};
  },[read,id,scope,thread,before,open,latest,attempt]);
  function navigate(values:string[]) { show(undefined);fail("");move(values); }
  return <section className={`related-chats ${className ?? ""}`} aria-label={title} data-direction={direction}>
    <div className="related-head">
      <button className="quiet related-toggle" aria-controls={region} aria-expanded={open} onClick={()=>expand(!open)}>
        <Icon/><span className="related-label">{title}</span>
        {direction==="outgoing" && initial && initial.items.length>1 && <span className="related-count">{initial.items.length}</span>}
        {!!running && (open || direction!=="history") && <span className="related-active">{translate("進行中 {0} 件",running)}</span>}<ChevronDown/>
      </button>
      {open && (before || next) && <nav aria-label={title}>
        <button className="quiet" aria-label={translate("前のページ")} disabled={!before} onClick={()=>navigate(pages.slice(0,-1))}><ChevronLeft/></button>
        {pages.length+1}
        <button className="quiet" aria-label={translate("次のページ")} disabled={!next} onClick={()=>next && navigate([...pages,next])}><ChevronRight/></button>
      </nav>}
    </div>
    <div id={region} hidden={!open}>
      {error ? <p role="alert">{error} <button onClick={()=>retry(attempt+1)}>{translate("再試行")}</button></p> :
        !page ? <small role="status">{translate("読み込み中…")}</small> : open && page.items.map(children)}
    </div>
  </section>;
}
