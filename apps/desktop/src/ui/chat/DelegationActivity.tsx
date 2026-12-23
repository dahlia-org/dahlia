import { useCallback } from "react";
import { ChevronRight, GitBranch, History } from "lucide-react";
import type { ChatTarget, DisplayMessage, Thread } from "../../contract/assistant";
import type { ChatClient, ChatLocation } from "../../contract/chat-window";
import { delegationActive, notificationActive, type DelegationCard, type DelegationPage } from "../../contract/delegations";
import { translate } from "../language";
import { DelegationStop } from "./DelegationStop";
import { delegationState } from "./DelegationReview";
import { RequestGroup } from "./RequestGroup";
import { RequestTime } from "./RequestTime";
import "./delegations.css";

type Props={api:ChatClient;address:ChatLocation;open:(item:DelegationCard)=>void};

function HelperRow({api,address,item,open}:Props & {item:DelegationCard}) {
  const active=notificationActive(item) || delegationActive(item);
  return <div className="helper-row" data-status={item.status} data-active={active || undefined}>
    <div className="related-line">
      <button className="quiet related-open helper-open" data-helper={item.id} aria-haspopup="dialog"
        onClick={event=>{event.currentTarget.focus({preventScroll:true});open(item);}}>
        <span className="related-info"><bdi>{item.title}</bdi>
          <bdi className="helper-preview" dir="auto" aria-description={item.summary ?? undefined}>{item.prompt}</bdi>
        </span>
        <span className="related-state"><span role="status">{delegationState(item)}</span><RequestTime item={item}/></span>
        <ChevronRight aria-hidden/>
      </button>
      {active && <DelegationStop api={api} address={address} item={item}/>}
    </div>
  </div>;
}

export function DelegationActivity({items,...props}:Props & {items:DelegationCard[]}) {
  return <RequestGroup<DelegationCard> className="helper-activity" title={translate("ヘルパーへの依頼")} icon={GitBranch}
    direction="outgoing" address={props.address} latest={{items}} active={delegationActive}>
    {item=><HelperRow key={item.id} {...props} item={item}/>}
  </RequestGroup>;
}

export function DelegationHistory({latest,messages,...props}:Props & {latest:DelegationPage;messages:DisplayMessage[]}) {
  if (!latest.next && latest.items.every(task=>messages.some(message=>message.helpers?.some(item=>item.id===task.id)))) return null;
  return <RequestGroup className="helper-activity" title={translate("ヘルパーの履歴")} icon={History} direction="history"
    address={props.address} latest={latest} active={delegationActive} read={props.api.delegationPage}>
    {item=><HelperRow key={item.id} {...props} item={item}/>}
  </RequestGroup>;
}

type BranchProps=Omit<Props,"address"> & {target:ChatTarget;parent:Thread};

export function DelegationBranch({api,target:{id,scope},parent,open}:BranchProps) {
  const latest=useCallback(()=>api.delegationPage({id,scope,thread:parent.id}),[api,id,scope,parent]);
  const address={id,scope,thread:parent.id};
  return <RequestGroup className="helper-branch" title={translate("ヘルパーへの依頼")} icon={GitBranch} direction="history"
    address={address} latest={latest} active={delegationActive} read={api.delegationPage}>
    {item=><HelperRow key={item.id} api={api} address={address} item={item} open={open}/>}
  </RequestGroup>;
}
