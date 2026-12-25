import { useEffect, useState } from "react";
import { Brain, ChevronDown, Wrench } from "lucide-react";
import type { DisplayMessage } from "../../contract/assistant";
import { thinkingStep, type ChatOperation, type OperationPage } from "../../contract/chat-work";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatClient } from "../../contract/chat-window";
import { requestError, translate } from "../language";
import { Timestamp } from "./MessageHeader";
import { operationFields, operationName, operationStatus } from "./operation-labels";

type Props={api:ChatClient;address:ChatAddress;attempt:string;revision?:number;answer?:DisplayMessage};

function Operation({item,live,answer}:{item:ChatOperation;live:boolean;answer?:DisplayMessage}) {
  const {name,status,input,output,excerpt,truncated,started}=item;
  const thinking=name===thinkingStep;
  const time=started ?? answer?.created;
  const label=thinking ? translate(status==="running" ? "思考中" : "思考") : operationName(name);
  const Icon=thinking ? Brain : Wrench;
  const heading=<>
    <Icon aria-hidden/><span>{label}</span>
    {status!=="completed" && !(thinking && status==="running") && <small>{operationStatus(status)}</small>}
    {time!==undefined && <Timestamp value={time} clock/>}
  </>;
  if (thinking && !excerpt && !answer) return <div className="thinking-step" data-state={status}>{heading}</div>;
  return <details className="chat-operation" data-state={status} open={live && !thinking}>
    <summary onMouseDown={event=>event.preventDefault()}>{heading}{!thinking && <ChevronDown aria-hidden/>}</summary>
    <div className="operation-info" tabIndex={0} role="group" aria-label={label}>
      {!thinking && <code>{name}</code>}
      {input && <p><b>{translate("引数")}</b>{operationFields(input)}</p>}
      {output && <p><b>{translate("結果")}</b>{operationFields(output)}</p>}
      {excerpt && <p className="operation-excerpt" dir="auto">{excerpt}{truncated && "…"}</p>}
      {truncated && <small>{translate("先頭のみ表示しています。")}</small>}
      {thinking && !excerpt && <p className="operation-excerpt" dir="auto"><b>{translate("最終回答")}</b>{answer?.body}</p>}
      {!thinking && !input && !output && !excerpt && <p>{translate("この操作は名前と状態だけを記録します。")}</p>}
    </div>
  </details>;
}

export function OperationList({api,address,attempt,revision,answer}:Props) {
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
    {page.items.map(item=><Operation key={item.position} item={item} live={revision!==undefined} answer={answer}/>)}
  </div>;
}
