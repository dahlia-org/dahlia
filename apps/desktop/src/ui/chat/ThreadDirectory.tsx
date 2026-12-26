import { useLayoutEffect, useRef, useState, type KeyboardEvent, type MouseEvent, type ReactNode } from "react";
import { CheckCheck, CornerUpLeft, X } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatHit, Thread } from "../../contract/assistant";
import { translate } from "../language";
import { extendSelection, matchingThreads, placementMarks, type Selection, type ThreadGroup } from "./thread-selection";
import type { ThreadShelf } from "./thread-shelf";
import { ThreadSection } from "./ThreadSection";

type Props=ThreadShelf & {
  api:ChatClient;
  hits?:Map<string,ChatHit>;
  renderSidebar?:(active:ReactNode,settled:ReactNode)=>ReactNode;
  branch?:(row:Thread)=>ReactNode;
};
type Menu={id:string;left:number;top:number};

export function ThreadDirectory({api,target,threads,agentThread,selected,open,disabled,error,hits,renderSidebar,drafts,branch}:Props) {
  const [selection,select]=useState<Selection>();
  const [pending,save]=useState(false);
  const [failure,fail]=useState<{message:string;settled?:boolean}>();
  const [menu,show]=useState<Menu>();
  const popup=useRef<HTMLDivElement>(null);
  const groups=matchingThreads(hits ? threads.filter(row=>hits.has(row.id)) : threads);
  const marked=selection ? groups[selection.group].filter(row=>row.id!==agentThread && selection.ids.has(row.id)) : [];
  const subject=threads.find(row=>row.id===menu?.id);
  const locked=disabled || pending;
  const unavailable=translate("実行中・待機中の会話は移動できません。");
  const reason=error || failure?.message || (marked.length && !placementMarks(marked).length ? unavailable : "");
  useLayoutEffect(()=>{
    const element=popup.current;
    if (!element || !menu) return;
    element.showPopover();
    element.style.left=`${Math.max(4,Math.min(menu.left,innerWidth-element.offsetWidth-6))}px`;
    element.style.top=`${Math.max(4,Math.min(menu.top,innerHeight-element.offsetHeight-6))}px`;
    element.querySelector("button")?.focus();
  },[menu]);

  function clear() {select(undefined);fail(undefined);show(undefined);}
  function choose(row:Thread,visible:Thread[],event:MouseEvent) {
    if (row.id!==agentThread && !row.archived && (event.metaKey || event.shiftKey)) {
      fail(undefined);
      select(extendSelection(selection,row.settled ? "settled" : "chat",visible.filter(item=>item.id!==agentThread),row.id,event));
    } else { clear(); open(row.id,hits?.get(row.id)?.position); }
  }
  function context(row:Thread,event:MouseEvent) {
    event.preventDefault();
    if (!marked.includes(row)) clear();
    const rect=event.currentTarget.getBoundingClientRect();
    show({id:row.id,left:event.clientX || rect.left+10,top:event.clientY || rect.bottom});
  }
  async function move(row:Thread) {
    if (locked || row.archived || row.id===agentThread) return;
    const report=(message:string)=>fail({message,settled:row.settled});
    const marks=placementMarks(marked.includes(row) ? marked : [row]);
    show(undefined);
    if (!marks.length) {report(unavailable);return;}
    save(true);
    try {
      const moved=await api.placeThreads({...target,threads:marks,settled:!row.settled});
      clear();
      if (!moved.length) report(translate("会話の状態が変わりました。選択し直してください。"));
    } catch (reason) {report(String(reason));}
    finally {save(false);}
  }

  const sidebar=!!renderSidebar;
  const supplemental=sidebar && target.scope==="agent";
  if (supplemental && !reason && !threads.length && !drafts.items.length) return renderSidebar(null,null);
  const showSettled=!supplemental || groups.settled.length>0;
  const atEnd=sidebar && showSettled && (failure ? failure.settled : selection?.group==="settled");
  const controls=<>
    {!!marked.length && <div className="thread-actions">
      <button className="quiet" aria-label={translate("選択を解除")} disabled={pending} onClick={clear}><X/></button>
      <span>{translate("{0} 件選択",marked.length)}</span>
      <button className="quiet" disabled={locked || !placementMarks(marked).length} onClick={()=>move(marked[0]!)}>
        {marked[0]!.settled ? <><CornerUpLeft/>{translate("復元")}</> : <><CheckCheck/>{translate("対応済みにする")}</>}
      </button>
    </div>}
    {reason && <p role="alert">{reason}</p>}
  </>;
  function section(group:ThreadGroup) {
    return <ThreadSection key={group} agentThread={agentThread} group={group} rows={groups[group]}
      selected={selected} marked={selection?.group===group ? selection.ids : undefined} disabled={locked} hits={hits} branch={branch}
      sidebar={sidebar} supplemental={supplemental} drafts={group==="chat" && !hits ? drafts : undefined} clear={clear} openDraft={thread=>{clear();open(thread);}} choose={choose} move={move} menu={context}/>;
  }
  function escape(event:KeyboardEvent) {
    if (event.key==="Escape" && (menu || marked.length)) {event.preventDefault();event.stopPropagation();clear();}
  }
  const directory=<div className="thread-directory" aria-busy={pending} onKeyDown={escape}>
    {!atEnd && controls}
    {section("chat")}
    {!sidebar && section("settled")}
    {section("archived")}
    {subject && <div ref={popup} popover="auto" className="thread-menu" role="menu" onToggle={event=>{
      if (event.newState==="closed") show(undefined);
    }}>
      <button role="menuitem" className="quiet" onClick={()=>move(subject)}>
        {subject.settled ? <><CornerUpLeft/>{translate("チャットに戻す")}</> : <><CheckCheck/>{translate("対応済みにする")}</>}
        {marked.includes(subject) && marked.length>1 && <span> · {marked.length}</span>}
      </button>
    </div>}
  </div>;
  if (!renderSidebar) return directory;
  return renderSidebar(directory,showSettled && <div className="thread-directory" aria-busy={pending} onKeyDown={escape}>
    {atEnd && controls}{section("settled")}
  </div>);
}
