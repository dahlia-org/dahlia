import { Archive, Bot, MessagesSquare, NotebookText } from "lucide-react";
import type { ChatHit } from "../../contract/assistant";
import { Highlight } from "../Highlight";
import { language, translate } from "../language";
import { date } from "../time";
import type { useChatSearch } from "./useChatSearch";

type Results=ReturnType<typeof useChatSearch>;

export function ChatLabel({title,hit}:{title:string;hit?:ChatHit}) {
  return <span className="chat-result-label">
    <bdi><Highlight text={title} match={hit?.position ? undefined : hit?.matchText}/></bdi>
    {hit?.position && hit.excerpt && <span><Highlight text={hit.excerpt} match={hit.matchText}/></span>}
  </span>;
}

export function ChatResults({results,open,selected}:{results:Results;open:(hit:ChatHit)=>void;selected?:string}) {
  const {items,more,pending,next,error}=results;
  const when=new Intl.DateTimeFormat(language(),{month:"short",day:"numeric"});
  return <div className="chat-results">
    {items.map(hit=>{
      const Icon=hit.target.scope==="personal" ? MessagesSquare : hit.target.scope==="agent" ? Bot : NotebookText;
      const owner=hit.label ?? translate("個人チャット");
      return <button type="button" className="row" key={hit.thread} aria-current={selected===hit.thread} onClick={()=>open(hit)}
        aria-description={`${owner} · ${hit.title}　${date(hit.updated)}`}>
        <span className="chat-result-owner"><Icon/><bdi className="truncate">{owner}</bdi>
          {hit.archived && <Archive aria-label={translate("保管済み")}/>}
          <time dateTime={new Date(hit.updated).toISOString()}>{when.format(hit.updated)}</time>
        </span>
        <ChatLabel title={hit.title} hit={hit}/>
      </button>;
    })}
    {error ? <p role="alert">{error}</p> : pending ? <p className="notice" role="status">{translate("検索中…")}</p>
      : !items.length ? <p className="notice" role="status">{translate("一致する会話はありません。")}</p>
      : more && <button type="button" className="quiet row" onClick={next}>{translate("さらに表示")}</button>}
  </div>;
}
