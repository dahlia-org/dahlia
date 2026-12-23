import { useState } from "react";
import { Inbox as InboxIcon, Plus } from "lucide-react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { InboxFilter } from "../../contract/tasks";
import { translate } from "../language";
import type { AgentPlace } from "../navigation";
import { useInbox } from "./agent-data";
import { TaskEditor } from "./TaskEditor";
import { TaskRow } from "./TaskRow";
import { PanelTask } from "./PanelTask";
import { InboxItems } from "./InboxItems";

const filters = {all: "すべて", unread: "未読", active: "進行中", resolved:"完了・見送り"} as const;
type Props = {
  api: Client; changes: EventTarget; agents: Agent[]; current?: Agent; settings: () => void; tasksOnly?:boolean;
  place: Extract<AgentPlace, {section: "inbox"}>; visit: (place: AgentPlace) => void;
};

export function Inbox({api, changes, agents, current, place, settings, visit, tasksOnly}: Props) {
  const {filter = "all", before, agent} = place;
  const {page, error, retry} = useInbox(api, changes, {agent, filter, before});
  const [assigning, setAssigning] = useState(false);
  const directory = new Map(agents.map(item => [item.id, item]));
  const showItems=!tasksOnly && !before && filter!=="active";
  const empty=page && !error && !page.tasks.length && <div className="empty"><InboxIcon/><b>{filter === "unread" ? translate("未読はありません")
    : tasksOnly ? filter==="all" && !before ? translate("まだタスクはありません。") : translate("該当するタスクはありません。")
    : filter === "resolved" ? translate("対応済みの項目やタスクはありません")
    : filter === "active" ? translate("進行中のタスクはありません") : translate("受信箱は空です")}</b></div>;
  return <section className="details agent-tasks">
    <div className="agent-task-toolbar">
      <div className="agent-filters">
        {(Object.keys(filters) as InboxFilter[]).map(key => <button key={key} aria-pressed={key === filter}
          onClick={() => visit({...place, filter: key, before: undefined})}>{translate(filters[key])}</button>)}
      </div>
      {current && (current.paused ? <button onClick={settings}>{translate("自動実行を設定")}</button>
        : <button className="primary" onClick={() => setAssigning(true)}><Plus/>{translate("タスクを依頼")}</button>)}
    </div>
    {current?.paused && <small>{translate("自動実行は停止中です。Agent の設定から有効にできます。")}</small>}
    {!!page?.pendingRecordings && <small role="status">{translate("録音の通知 {0} 件をタスクに登録できていません。自動で再試行します。",page.pendingRecordings)}</small>}
    {showItems ? <InboxItems key={`${agent}:${filter==="resolved"}`} agent={agent} api={api} changes={changes} directory={directory} visit={visit} resolved={filter==="resolved"} empty={empty}/> : empty}
    {error ? <div role="alert">{error}<button onClick={retry}>{translate("再試行")}</button></div>
      : !page ? <p role="status">{translate("読み込み中…")}</p>
      : !tasksOnly && !!page.tasks.length && <h3 className="inbox-group">{translate("タスク")}</h3>}
    {page?.tasks.map(task => {
      const row=<TaskRow key={`${task.id}:${task.revision}`} task={task} agent={directory.get(task.agent)} api={api} visit={visit} compact={tasksOnly}/>;
      return tasksOnly ? <PanelTask key={task.id} task={task}>{row}</PanelTask> : row;
    })}
    {(before || page?.next) && <div className="actions">
      {before && <button onClick={() => visit({...place, before: undefined})}>{translate("最新のタスク")}</button>}
      {page?.next && <button onClick={() => visit({...place, before: page.next})}>{translate("以前のタスク")}</button>}
    </div>}
    {assigning && current && <TaskEditor api={api} agent={current} initial="once" close={() => setAssigning(false)} saved={() => {
      setAssigning(false);
      visit({page: "ai", agent, section: "inbox"});
    }}/>}
  </section>;
}
