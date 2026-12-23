import { useEffect, useState } from "react";
import { ChevronRight, Users } from "lucide-react";
import type { CalendarRequests, Occurrence } from "../../contract/calendar";
import type { CalendarAttendee } from "../../contract/calendar-attendees";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import "./attendees.css";

type Props = Occurrence & {api:RequestClient<Pick<CalendarRequests,"linkedAttendees">>; id:string};

function Invitees({api,id,event,start}:Props) {
  const [people,setPeople] = useState<CalendarAttendee[]>();
  const [error,setError] = useState("");
  const [attempt,setAttempt] = useState(0);
  const [query,setQuery] = useState("");
  const [limit,setLimit] = useState(20);
  useEffect(()=>{
    let active = true;
    api.linkedAttendees({id,event,start}).then(
      result=>{ if (active) setPeople(result); },
      reason=>{ if (active) setError(requestError(reason)); },
    );
    return ()=>{ active=false; };
  },[api,id,event,start,attempt]);
  if (error) return <div className="actions" role="alert">{error}
    <button type="button" onClick={()=>{setError(""); setAttempt(value=>value+1);}}>{translate("再試行")}</button>
  </div>;
  if (!people) return <small role="status">{translate("読み込み中…")}</small>;
  const needle = query.trim().normalize("NFKC").toLowerCase();
  const results = needle ? people.filter(person=>person.email.includes(needle) || person.displayName?.normalize("NFKC").toLowerCase().includes(needle)) : people;
  return <div className="invitee-list">
    <small>{translate("紐付けた時点の招待先です。実際の出席状況とは異なります。")}</small>
    {people.length>6 && <input type="search" value={query} aria-label={translate("名前やメールアドレスで絞り込む")}
      placeholder={translate("名前やメールアドレスで絞り込む")} onChange={change=>{setQuery(change.target.value); setLimit(20);}}/>}
    {!results.length && <p role="status">{translate("該当する招待者はいません。")}</p>}
    <ul>{results.slice(0,limit).map(({displayName,email})=><li key={email}>
      {displayName && <bdi>{displayName}</bdi>}<bdi dir="ltr">{email}</bdi>
    </li>)}</ul>
    {results.length>limit && <button type="button" onClick={()=>setLimit(value=>value+20)}>{translate("さらに表示（残り{0}人）",results.length-limit)}</button>}
  </div>;
}

export function LinkedAttendees({count,...props}:Props & {count:number}) {
  const [open,setOpen] = useState(false);
  return <div className="linked-attendees">
    <button type="button" aria-expanded={open} onClick={()=>setOpen(!open)}>
      <Users aria-hidden="true"/>{translate("予定の招待者（{0}人）",count)}<ChevronRight aria-hidden="true"/>
    </button>
    {open && <Invitees {...props}/>}
  </div>;
}
