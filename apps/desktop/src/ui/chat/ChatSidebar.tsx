import { useEffect, useMemo, useState, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import type { Thread } from "../../contract/assistant";
import { AutomationList } from "../agents/AutomationList";
import { AgentSidebar } from "../agents/AgentSidebar";
import { requestError, translate } from "../language";
import type { AgentPlace } from "../navigation";
import { affectsConversation, latestRequest, observeWorkspace } from "../workspace-changes";
import { DraftOption } from "./ThreadSection";
import { ThreadDirectory } from "./ThreadDirectory";
import { chatPrefix } from "./draft-text";
import { agentHome, type ThreadShelf } from "./thread-shelf";
import { useDraftDirectory } from "./useDraftDirectory";

type Props = {calendarEnabled?:boolean; api:Client; changes:EventTarget; workspace:string; shelf?:ThreadShelf; place?:AgentPlace; visit:(place:AgentPlace)=>void};
const personal = {scope:"personal", id:""} as const;

function sections(active:ReactNode, settled:ReactNode) {
  return <>{active}{settled && <div className="thread-tail">{settled}</div>}</>;
}

function PersonalThreads({api, changes, workspace, visit, shelf}:Props) {
  const [threads, load] = useState<Thread[]>();
  const [error, fail] = useState("");
  const [draftError, failDraft] = useState("");
  const drafts = useDraftDirectory({api, changes, ...personal, prefix:chatPrefix(personal, workspace), fail:failDraft});
  useEffect(() => {
    const request = latestRequest();
    const refresh = () => request.run(() => api.conversations({...personal, thread:""}), data => {
      load(data.threads);
      fail("");
    }, reason => fail(requestError(reason)));
    const stop = observeWorkspace(changes, change => { if (affectsConversation(change, personal)) void refresh(); });
    void refresh();
    return () => { stop(); request.cancel(); };
  }, [api, changes]);
  if (!threads && !error) return <p className="notice" role="status">{translate("読み込み中…")}</p>;
  return <ThreadDirectory api={api} target={personal} threads={threads ?? []} drafts={{...drafts, canCreate:true, buttonOnly:shelf?.target.scope==="agent"}}
    disabled={false} error={error || draftError} open={(thread, position) => visit({page:"ai", thread, position})} renderSidebar={sections}/>;
}

export function ChatSidebar(props:Props) {
  const {api, changes, place, visit, shelf} = props;
  const [automations,showAutomations]=useState(false);
  const home = useMemo(() => shelf && agentHome(shelf), [shelf]);
  return <>
    {automations && <AutomationList calendarEnabled={props.calendarEnabled} api={api} changes={changes} visit={visit} close={()=>showAutomations(false)}/>}
    <AgentSidebar showAutomations={()=>showAutomations(true)} place={place} visit={visit} dialogue={home?.dialogue} otherSelected={home?.otherSelected}/>
    {shelf && home && !!shelf.drafts.items.length && <div className="thread-directory">
      {shelf.drafts.items.map(row=><DraftOption key={row.thread} row={row} current={row.thread===shelf.drafts.current}
        disabled={shelf.disabled} open={shelf.open}/>)}
    </div>}
    {shelf && !home ? <ThreadDirectory api={api} {...shelf} key={`${shelf.target.scope}:${shelf.target.id}`} renderSidebar={sections}/>
      : <PersonalThreads {...props}/>}
  </>;
}
