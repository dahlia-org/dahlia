import { useLayoutEffect, useRef, useState } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
import type { ChatClient } from "../../contract/chat-window";
import type { Delegation } from "../../contract/delegations";
import { requestError, translate } from "../language";
import { CopyChatText, MessageText } from "./MessageText";

type Props={api:ChatClient;item:Delegation;read:(page:number)=>Promise<string>};

export function DelegationAnswer({api,item,read}:Props) {
  const answer=useRef<HTMLElement>(null);
  const previous=useRef(0);
  const [{page,text},show]=useState({page:0,text:item.excerpt});
  useLayoutEffect(()=>{
    if (previous.current!==page) answer.current?.scrollIntoView({block:"start"});
    previous.current=page;
  },[page]);
  const [loading,setLoading]=useState(false);
  const [failure,fail]=useState<{page:number;message:string}>();
  async function move(next:number) {
    if (loading || next<0 || next>=item.answerPages) return;
    setLoading(true);
    fail(undefined);
    try { show({page:next,text:next===0 ? item.excerpt : await read(next)}); }
    catch (reason) { fail({page:next,message:requestError(reason)}); }
    finally { setLoading(false); }
  }
  const title=translate("ヘルパーの回答");
  return <section className="helper-answer" ref={answer} aria-label={title} aria-busy={loading}>
    <div className="helper-answer-heading">
      <small>{title}</small>
      {item.truncated && <nav aria-label={title}>
        <button className="quiet" disabled={loading || !page} onClick={()=>move(page-1)} aria-label={translate("前のページ")}><ChevronLeft/></button>
        <span role="status">{loading ? translate("読み込み中…") : `${page+1} / ${item.answerPages}`}</span>
        <button className="quiet" disabled={loading || page+1>=item.answerPages} onClick={()=>move(page+1)} aria-label={translate("次のページ")}><ChevronRight/></button>
      </nav>}
      {text && <CopyChatText key={page} api={api} text={text} label={translate(item.truncated ? "このページをコピー" : "回答をコピー")}/>}
    </div>
    {failure && <div role="alert">{failure.message} <button className="quiet" onClick={()=>move(failure.page)}>{translate("再試行")}</button></div>}
    {item.truncated ? <p dir="auto">{text}</p> : text && <MessageText api={api} text={text}/>}
    {item.truncated && <small>{translate("続きを読んでもモデルには送信されません。")}</small>}
  </section>;
}
