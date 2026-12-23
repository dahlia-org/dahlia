import { useEffect, useRef, useState } from "react";
import { Search, X } from "lucide-react";
import type { ThreadShelf } from "./thread-shelf";
import type { ChatClient } from "../../contract/chat-window";
import type { DelegationCard } from "../../contract/delegations";
import { translate } from "../language";
import { DelegationBranch } from "./DelegationActivity";
import { DelegationReader } from "./DelegationReader";
import { ThreadDirectory } from "./ThreadDirectory";
import { useChatSearch } from "./useChatSearch";

type Props = Omit<ThreadShelf,"disabled"|"error"> & {api:ChatClient;close:()=>void};

export function ThreadPicker({api,target,threads,agentThread,selected,open,close,drafts}:Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [query,search] = useState("");
  const [reading,read]=useState<{thread:string;item:DelegationCard}>();
  const parent=reading && threads.find(row=>row.id===reading.thread);
  const results=useChatSearch(api,{surface:"history",target,query});
  const hits=query.trim() ? new Map(results.items.map(hit=>[hit.thread,hit])) : undefined;
  useEffect(()=>{
    const element = dialog.current!;
    element.showModal();
    return ()=>element.close();
  },[]);
  function choose(id:string,position?:number) {
    close();
    if (id !== (selected?.id ?? drafts.current) || position) open(id,position);
  }
  return <><dialog className="thread-picker" ref={dialog} aria-label={translate("会話履歴")} onCancel={close}
    onKeyDown={event=>{
      if (event.nativeEvent.isComposing) return;
      const targets = Array.from(event.currentTarget.querySelectorAll<HTMLElement>("input,[data-choice]:enabled,.related-toggle,.helper-open"));
      const index = targets.indexOf(event.target as HTMLElement);
      if (index<0) return;
      if (event.key==="Enter" && index===0) { event.preventDefault(); targets[1]?.click(); }
      if (event.key==="ArrowDown" || event.key==="ArrowUp") {
        event.preventDefault();
        targets[index+(event.key==="ArrowDown" ? 1 : -1)]?.focus();
      }
    }}>
    <div className="thread-search"><Search/><input autoFocus type="search" value={query} maxLength={160} aria-label={translate("会話名・発言を検索")}
      placeholder={translate("会話名・発言を検索")} onChange={event=>search(event.target.value)}/>
      <button className="quiet" onClick={close} aria-label={translate("閉じる")}><X/></button>
    </div>
    <div className="thread-results" key={query}>
      {results.error ? <p role="alert">{results.error}</p> : hits && !hits.size && !results.pending && <p role="status">{translate("一致する会話はありません。")}</p>}
      <ThreadDirectory api={api} target={target} threads={threads} agentThread={agentThread} selected={selected} open={choose} disabled={false} hits={hits} drafts={drafts}
        branch={hits ? undefined : row=>row.hasHelpers && <DelegationBranch api={api} target={target} parent={row} open={item=>read({thread:row.id,item})}/>}/>
      {results.pending ? <p role="status">{translate("検索中…")}</p> : results.more && <button className="quiet thread-more" data-choice onClick={results.next}>{translate("さらに表示")}</button>}
    </div>
  </dialog>
    {reading && parent && <DelegationReader key={reading.item.id} api={api} address={{...target,thread:parent.id}} parent={parent}
      item={reading.item} close={()=>read(undefined)} openParent={()=>choose(parent.id)}/>}
  </>;
}
