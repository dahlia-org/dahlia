import { useId, useState } from "react";
import { ChevronDown, History } from "lucide-react";
import type { Agent, DisplayMessage } from "../../contract/assistant";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatWork, LiveWork, NoticeWorkPage } from "../../contract/chat-work";
import type { ChatClient } from "../../contract/chat-window";
import { AgentAvatar } from "../agents/AgentAvatar";
import { translate } from "../language";
import { Timestamp } from "./MessageHeader";
import { OperationList } from "./OperationList";
import { RequestGroup } from "./RequestGroup";
import { ElapsedTime } from "./RequestTime";
import { threadOriginLabel } from "./thread-origin";
import "./work-log.css";

type Live={runId:string;started?:number;work?:LiveWork};
type Context={api:ChatClient;address:ChatAddress;agent?:Agent};
type Props=Context & (
  {live:Live;message?:never;work?:never;noticeStarted?:never} | {live?:never;message?:DisplayMessage;work?:ChatWork;noticeStarted?:number}
);
const unfinished={cancelled:"生成を中止",interrupted:"実行を中断",failed:"回答に失敗"} as const;

export function NoticeHistory({latest,...context}:Context & {latest:NoticeWorkPage}) {
  return <RequestGroup title={translate("回答のない Agent の操作履歴")} icon={History} direction="history"
    address={context.address} latest={latest} active={()=>false} read={context.api.noticeWorkPage}>
    {item=><WorkLog key={item.attempt} {...context} work={item} noticeStarted={item.started}/>}
  </RequestGroup>;
}

export function WorkLog({api,address,agent,live,message,work,noticeStarted}:Props) {
  const [open,expand]=useState(!message && noticeStarted===undefined);
  const region=useId();
  const attempt=live?.runId ?? work?.attempt;
  const count=live?.work?.count ?? work?.count ?? 0;
  const duration=work?.duration;
  const time=message?.created ?? live?.started;
  const timedAnswer=work?.status==="answered" && duration!==undefined;
  const content=<>
    {agent && <span role="img" aria-label={agent.name}><AgentAvatar profile={agent}/></span>}
    {message?.threadOrigin && <bdi>{threadOriginLabel(message.threadOrigin)}</bdi>}
    {message?.agentTurn && <span className="steer-label">{translate(message.agentTurn==="notice" ? "イベント通知" : "最初のメッセージ")}</span>}
    {work && work.status!=="answered" && <span>{translate(unfinished[work.status])}</span>}
    {live && agent && live.started!==undefined && <ElapsedTime start={live.started}/>}
    {timedAnswer && <span className="work-duration">{duration<1000 ? translate("1 秒未満で完了") : translate("{0} 秒で完了",Math.round(duration/1000))}</span>}
    {count>0 && <span className="work-count">{!timedAnswer && translate("操作 {0} 件",count)}<ChevronDown aria-hidden/></span>}
  </>;
  return <div className="work-log" data-state={live ? "running" : work?.status ?? "answered"}>
    <div className="work-heading">
      {count ? <button className="quiet work-toggle" aria-description={translate("操作 {0} 件",count)} aria-expanded={open} aria-controls={region}
        onMouseDown={event=>event.preventDefault()} onClick={()=>expand(!open)}>{content}</button>
        : <div className="work-label">{content}</div>}
      {noticeStarted!==undefined && <Timestamp value={noticeStarted}/>}
      {time!==undefined && <Timestamp value={time} clock/>}
    </div>
    {count>0 && attempt && <div id={region} hidden={!open}>
      {open && <OperationList api={api} address={address} attempt={attempt} revision={live?.work?.revision} answer={message}/>}
    </div>}
  </div>;
}
