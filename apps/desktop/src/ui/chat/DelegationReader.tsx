import { useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import { ChevronLeft, ChevronRight, GitBranch, X } from "lucide-react";
import type { Thread } from "../../contract/assistant";
import type { ChatClient, ChatLocation } from "../../contract/chat-window";
import { delegationActive, notificationActive, type Delegation, type DelegationCard } from "../../contract/delegations";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError, translate } from "../language";
import { modelLabel } from "../reasoning";
import { date } from "../time";
import { DelegationAnswer } from "./DelegationAnswer";
import { delegationState } from "./DelegationReview";
import { DelegationStop } from "./DelegationStop";
import { RequestTime } from "./RequestTime";

type Props={api:ChatClient;address:ChatLocation;item:DelegationCard;parent?:Thread;close:()=>void;openParent?:()=>void};

function useDelegation({api,address,item,parent}:Props) {
  const {id,scope,thread}=address;
  const task=item.id;
  const refresh=delegationActive(item) || notificationActive(item) ? parent : undefined;
  const [detail,display]=useState<Delegation>();
  const [attempt,retry]=useState(0);
  const [error,fail]=useState("");
  useEffect(()=>{
    let current=true;
    api.delegationDetails({id,scope,thread,task}).then(value=>{
      if (current) {display(value);fail("");}
    },reason=>{if (current) fail(requestError(reason));});
    return ()=>{current=false;};
  },[api,id,scope,thread,task,refresh,attempt]);
  return {detail,error,reload:()=>{fail("");retry(attempt+1);}};
}

export function DelegationReader(props:Props) {
  const {api,address,parent,item,close}=props;
  const {id,scope,thread}=address;
  const dialog=useRef<HTMLDialogElement>(null);
  const heading=useId();
  const {detail,error,reload}=useDelegation(props);
  const current=detail ?? item;
  const active=delegationActive(current) || notificationActive(current);
  const back=parent?.title || translate("依頼元の会話を開く");
  useLayoutEffect(()=>{
    const element=dialog.current!;
    element.showModal();
    return ()=>element.close();
  },[]);
  function dismiss() {
    dialog.current?.close();
    close();
  }
  return <dialog className="helper-reader" ref={dialog} aria-labelledby={heading} onCancel={dismiss}
    onClick={event=>{if (clickedBackdrop(event)) dismiss();}}>
    <div className="helper-path">
      <button className="quiet helper-back" onClick={()=>{dismiss();props.openParent?.();}} aria-description={back} aria-label={translate("依頼元の会話を開く")}>
        <ChevronLeft/><bdi>{back}</bdi>
      </button>
      <ChevronRight aria-hidden/><span><GitBranch/>{translate("ヘルパーへの依頼")}</span>
      <button className="quiet" onClick={dismiss} aria-label={translate("閉じる")}><X/></button>
    </div>
    <div className="helper-detail" tabIndex={0}>
      <h2 id={heading} dir="auto">{item.title}</h2>
      <div className="helper-state" data-active={active || undefined} data-status={current.status}>
        <span role="status">{delegationState(current)}</span><RequestTime item={current}/>
        {detail && <bdi>{modelLabel(detail)}</bdi>}
        {active && !error && <DelegationStop api={api} address={address} item={current}/>}
      </div>
      {error ? <div role="alert">{error} <button className="quiet" onClick={reload}>{translate("再試行")}</button></div> :
        !detail ? <small role="status">{translate("読み込み中…")}</small> : <>
          <small>{translate("依頼内容")} · <time dateTime={new Date(item.created).toISOString()}>{date(item.created)}</time></small>
          <p className="helper-prompt" dir="auto">{detail.prompt}</p>
          {detail.summary && <><small>{translate("結果の要約")}</small><p dir="auto">{detail.summary}</p></>}
          {detail.excerpt && <DelegationAnswer api={api} item={detail} read={page=>api.delegationResult({id,scope,thread,task:item.id,page})}/>}
          {detail.status==="interrupted" && <p>{translate("自動で再送していません。必要なら新たに依頼してください。")}</p>}
          {detail.status==="failed" && <p>{translate("回答を取得できませんでした。接続とモデルを確認してください。")}</p>}
        </>}
    </div>
  </dialog>;
}
