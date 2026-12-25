import { MessagesSquare } from "lucide-react";
import type { DisplayMessage } from "../../contract/assistant";
import { helperLabel } from "../agents/task-label";
import { language, translate } from "../language";
import { threadOriginLabel } from "./thread-origin";

export function Timestamp({value,clock=false}:{value:number;clock?:boolean}) {
  const time=new Date(value);
  const locale=language();
  return <time className={clock ? "work-clock" : undefined} dateTime={time.toISOString()} aria-description={time.toLocaleString(locale)}>
    {clock ? time.toLocaleTimeString(locale,{hour:"2-digit",minute:"2-digit",hourCycle:"h23"})
      : time.toLocaleString(locale,{month:"short",day:"numeric",hour:"2-digit",minute:"2-digit"})}
  </time>;
}

export function MessageHeader({message}:{message:DisplayMessage}) {
  const {threadOrigin,notice,agentTurn,steer}=message;
  if (!threadOrigin && !agentTurn && !steer) return null;
  if (threadOrigin==="notice") return <header>
    <MessagesSquare aria-hidden/>
    <b>{threadOriginLabel(threadOrigin)}</b>
    {notice?.source && <bdi>{notice.source}</bdi>}
    {notice && <span className="notice-status" data-state={notice.status}>
      {helperLabel(notice.status)}{notice.finished!==null && <Timestamp value={notice.finished}/>}
    </span>}
  </header>;
  return <header>
    {threadOrigin && <b>{threadOriginLabel(threadOrigin)}</b>}
    {steer && <span className="steer-label">{translate("追加指示")}</span>}
    {agentTurn && <span className="steer-label">{translate(agentTurn==="notice" ? "イベント通知" : "最初のメッセージ")}</span>}
  </header>;
}
