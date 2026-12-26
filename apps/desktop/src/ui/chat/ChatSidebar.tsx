import { useEffect, useMemo, useState, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import type { Thread } from "../../contract/assistant";
import { AgentSidebar } from "../agents/AgentSidebar";
import { requestError, translate } from "../language";
import type { AgentPlace } from "../navigation";
import { affectsConversation, latestRequest, observeWorkspace } from "../workspace-changes";
import { ThreadDirectory } from "./ThreadDirectory";
import { chatPrefix } from "./draft-text";
import { sidebarHistory, type ThreadShelf } from "./thread-shelf";
import { useDraftDirectory } from "./useDraftDirectory";

type Props = {api:Client; changes:EventTarget; workspace:string; shelf?:ThreadShelf; place?:AgentPlace; visit:(place:AgentPlace)=>void};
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
  const {api, place, visit, shelf} = props;
  const history = useMemo(() => shelf && sidebarHistory(shelf), [shelf]);
  return <>
    <AgentSidebar place={place} visit={visit} dialogue={history?.dialogue} otherSelected={history?.otherSelected}/>
    {shelf && history ? <ThreadDirectory api={api} {...shelf} threads={history.threads} key={`${shelf.target.scope}:${shelf.target.id}`}
      renderSidebar={shelf.target.scope==="agent" ? (active,settled)=><>{active}{settled}</> : sections}/> : null}
    {(!shelf || shelf.target.scope==="agent") && <PersonalThreads {...props}/>}
  </>;
}
