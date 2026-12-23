import { useEffect, useState } from "react";
import { Check, ChevronDown, CircleAlert, CircleDashed, Minus, Pause } from "lucide-react";
import type { ChatOperation, OperationPage } from "../../contract/chat-work";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import { requestError, translate } from "../language";
import { operationFields, operationName, operationStatus } from "./operation-labels";

const icons={running:CircleDashed,completed:Check,failed:CircleAlert,declined:Minus,interrupted:Pause};
type Props={api:ChatClient;address:ChatAddress;attempt:string;revision?:number};

function Operation({item,live}:{item:ChatOperation;live:boolean}) {
  const {name,status,input,output,excerpt,truncated}=item;
  const Icon=icons[status];
  return <details className="chat-operation" data-state={status} open={live}>
    <summary>
      <Icon aria-hidden/><span>{operationName(name)}</span><small>{operationStatus(status)}</small><ChevronDown aria-hidden/>
    </summary>
    <div className="operation-info" tabIndex={0} role="group" aria-label={operationName(name)}>
      <code>{name}</code>
      {input && <p><b>{translate("引数")}</b>{operationFields(input)}</p>}
      {output && <p><b>{translate("結果")}</b>{operationFields(output)}</p>}
      {excerpt && <p className="operation-excerpt" dir="auto">{excerpt}{truncated && "…"}</p>}
      {truncated && <small>{translate("先頭のみ表示しています。")}</small>}
      {!input && !output && !excerpt && <p>{translate("この操作は名前と状態だけを記録します。")}</p>}
    </div>
  </details>;
}

export function OperationList({api,address,attempt,revision}:Props) {
  const {id,scope,thread}=address;
  const [before,move]=useState<number>();
  const [page,display]=useState<OperationPage>();
  const [error,fail]=useState("");
  const [reload,retry]=useState(0);
  useEffect(()=>{
    let current=true;
    api.chatOperations({id,scope,thread,attempt,before}).then(value=>{
      if (current) {display(value);fail("");}
    },reason=>{ if (current) fail(requestError(reason)); });
    return ()=>{current=false;};
  },[api,id,scope,thread,attempt,revision,before,reload]);
  function navigate(cursor?:number) { display(undefined);move(cursor); }
  if (error) return <div role="alert">{error} <button className="quiet" onClick={()=>{fail("");retry(reload+1);}}>{translate("再試行")}</button></div>;
  if (!page) return <small role="status">{translate("読み込み中…")}</small>;
  const {before:older,nextBefore:newer}=page;
  return <div className="operation-list">
    {(older || before) && <nav>
      <button className="quiet" disabled={!older} onClick={()=>navigate(older)}>{translate("古い操作")}</button>
      <button className="quiet" disabled={!newer} onClick={()=>navigate(newer)}>{translate("新しい操作")}</button>
      {before && revision!==undefined && <button className="quiet" onClick={()=>navigate()}>{translate("最新の操作")}</button>}
    </nav>}
    {page.items.map(item=><Operation key={item.position} item={item} live={revision!==undefined}/>)}
  </div>;
}
