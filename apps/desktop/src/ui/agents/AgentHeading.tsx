import { CalendarClock, ChevronRight, History, Inbox, LayoutGrid, MessagesSquare, Plus, Settings2 } from "lucide-react";
import type { Agent } from "../../contract/assistant";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useAgentDirectory } from "./AgentDirectory";
import { AgentSwitcher } from "./AgentSwitcher";
import { ViewSwitcher } from "./AgentViews";
import { Unread } from "./Unread";
import type { ViewActions } from "./useAgentViews";

type Props={current?:Agent;place:AgentPlace;visit:(place:AgentPlace)=>void;views:ViewActions;edit:(agent?:Agent)=>void};
const pages=[["events","イベント履歴",History],["schedules","自動実行",CalendarClock],["views","ホームとビュー",LayoutGrid]] as const;

export function AgentHeading({current,place,visit,views,edit}:Props) {
  const {agents,counts}=useAgentDirectory();
  const section=place.section ?? "chat";
  const showViews=current && (section==="chat" || section==="view");
  const chat=()=>visit({page:"ai",agent:place.agent});
  return <nav className="agent-heading agent-tabs" aria-label={translate("Agent のページ")}>
    <div className="agent-breadcrumb">
      <AgentSwitcher agents={agents ?? []} current={current} counts={counts} visit={visit} create={()=>edit()}
        allInbox={!current && section==="inbox"}/>
      {showViews && <><ChevronRight aria-hidden/>
        <ViewSwitcher views={views} path={place.section==="view" ? place.path : undefined} chat={chat}/>
      </>}
    </div>
    <div className="agent-pages">
      {!showViews && <button aria-pressed={section==="chat"} onClick={chat}><MessagesSquare/>{translate("チャット")}</button>}
      <button aria-pressed={section==="inbox"} onClick={()=>visit({page:"ai",agent:place.agent,section:"inbox"})}>
        <Inbox/>{translate("受信箱")}<Unread count={current ? counts.byAgent[current.id] : counts.total}/>
      </button>
      {current && pages.map(([key,label,Icon])=><button key={key} className="agent-page-action" aria-pressed={section===key}
        onClick={()=>visit({page:"ai",agent:current.id,section:key})}><Icon/><span>{translate(label)}</span></button>)}
    </div>
    <div className="agent-tools">
      {current && <button aria-label={translate("Agent の設定")} onClick={()=>edit(current)}><Settings2/></button>}
      <button aria-label={translate("Agent を作成")} onClick={()=>edit()}><Plus/>{!current && <span>{translate("Agent を作成")}</span>}</button>
    </div>
  </nav>;
}
