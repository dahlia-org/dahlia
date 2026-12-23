import { useState } from "react";
import { CircleStop } from "lucide-react";
import type { ChatClient, ChatLocation } from "../../contract/chat-window";
import { notificationActive, type DelegationCard } from "../../contract/delegations";
import { requestError, translate } from "../language";

type Props={api:ChatClient;address:ChatLocation;item:DelegationCard};

export function DelegationStop({api,address,item}:Props) {
  const [stopping,setStopping]=useState(false);
  const [error,fail]=useState("");
  const notification=notificationActive(item);
  const summarizing=item.delivery==="relaying";
  async function cancel() {
    setStopping(true);fail("");
    const {id,scope,thread}=address;
    try { await api.stopDelegation({id,scope,thread,task:item.id,notification}); }
    catch (reason) { fail(requestError(reason)); }
    finally { setStopping(false); }
  }
  return <>
    <button className="quiet helper-stop" disabled={stopping} onClick={cancel}
      aria-label={translate(summarizing ? "{0} の結果の整理を中止" : notification ? "{0} の自動共有を停止" : "{0} の依頼を中止",item.title)}>
      <CircleStop/>{translate(summarizing ? "整理を中止" : notification ? "共有を停止" : "中止")}</button>
    {error && <p role="alert">{error}</p>}
  </>;
}
