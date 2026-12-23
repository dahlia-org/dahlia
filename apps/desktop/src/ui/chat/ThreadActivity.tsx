import { useState } from "react";
import { ArrowDownLeft, ArrowUpRight, CircleStop, MessagesSquare } from "lucide-react";
import type { ChatClient, ChatLocation } from "../../contract/chat-window";
import { threadRunActive, type ThreadRun, type ThreadRunPage } from "../../contract/thread-runs";
import { helperLabel } from "../agents/task-label";
import { requestError, translate } from "../language";
import { modelLabel } from "../reasoning";
import { RequestGroup } from "./RequestGroup";
import { RequestTime } from "./RequestTime";

type Props={api:ChatClient;address:ChatLocation;latest:ThreadRunPage};
type RowProps=Omit<Props,"latest"> & {item:ThreadRun};

function ThreadRow({api,address,item}:RowProps) {
  const [pending,setPending]=useState(false);
  const [error,fail]=useState("");
  const {destination,parent,status,delivery}=item;
  const outgoing=parent===address.thread;
  const input={id:address.id,scope:address.scope,thread:address.thread,parent,destination,run:item.id};
  const active=threadRunActive(item);
  const sharing=outgoing && !active && (delivery==="pending" || delivery==="relaying");
  const state=sharing ? translate(delivery==="pending" ? "結果の共有待ち" : "結果を整理中") : helperLabel(status);
  const Direction=outgoing ? ArrowUpRight : ArrowDownLeft;
  const label=translate(outgoing ? "依頼先の会話を開く" : "依頼元の会話を開く");
  async function act(action:"open"|"stop") {
    setPending(true);fail("");
    try {
      if (action==="open") await api.openRelated(input);
      else await api.stopThreadRun({...input,notification:sharing});
    } catch (reason) { fail(requestError(reason)); }
    finally { setPending(false); }
  }
  return <div className="related-row" data-state={sharing ? "running" : status}>
    <div className="related-line">
      <button className="quiet related-open" disabled={pending} onClick={()=>act("open")} aria-description={`${label} · ${modelLabel(item.model)}`}>
        <span className="related-direction"><Direction/></span>
        <span className="related-info"><bdi aria-label={`${label}: ${item.title}`}>{item.title}</bdi><bdi dir="auto">{item.prompt}</bdi></span>
        <span className="related-state"><span role="status">{state}</span>
          <RequestTime item={item}/>
        </span>
      </button>
      {(active || sharing) && <button className="quiet related-stop" onClick={()=>act("stop")} disabled={pending}
        aria-description={translate(sharing ? "共有を停止" : "依頼を中止")} aria-label={translate(sharing ? "{0} の自動共有を停止" : "{0} の依頼を中止",item.title)}>
        <CircleStop/></button>}
    </div>
    {outgoing && status==="completed" && delivery==="held" && <small>{translate("結果は共有されていません。")}</small>}
    {status==="interrupted" && <small>{translate("自動で再送していません。必要なら新たに依頼してください。")}</small>}
    {error && <p role="alert">{error}</p>}
  </div>;
}

export function ThreadActivity({api,address,latest}:Props) {
  const outgoing=latest.items[0]?.parent===address.thread;
  return <RequestGroup title={translate(outgoing ? "依頼した会話" : "受け取った依頼")} icon={MessagesSquare}
    direction={outgoing ? "outgoing" : "incoming"} address={address} latest={latest} active={threadRunActive}
    read={outgoing ? undefined : api.incomingRunPage}>
    {item=><ThreadRow key={item.id} api={api} address={address} item={item}/>}
  </RequestGroup>;
}
