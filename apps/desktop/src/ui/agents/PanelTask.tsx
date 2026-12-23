import { useState, type ReactNode } from "react";
import { ChevronDown } from "lucide-react";
import { workerActive, type InboxTask } from "../../contract/tasks";
import { translate } from "../language";
import { date } from "../time";
import { taskLabel } from "./task-label";

export function PanelTask({task,children}:{task:InboxTask;children:ReactNode}) {
  const [open,setOpen]=useState(false);
  const unread=!workerActive(task) && !task.seen;
  const resolution=task.resolution==="done" ? translate("完了") : task.resolution==="dismissed" ? translate("見送り済み") : undefined;
  return <section className="panel-task" data-notice={task.status==="completed" ? task.notice : undefined}>
    <button className="panel-task-summary" aria-expanded={open} onClick={()=>setOpen(!open)}>
      <span className="panel-task-heading">
        {unread && <span className="unread-dot" aria-label={translate("未読")}/>}
        <span className="task-badge" data-status={task.status}>{taskLabel(task)}</span>
        {resolution && <span>{resolution}</span>}
        <time dateTime={new Date(task.created).toISOString()}>{date(task.created)}</time><ChevronDown aria-hidden/>
      </span>
      <bdi>{task.prompt}</bdi>
      {!open && task.preview && <bdi className="panel-task-preview">{task.preview}</bdi>}
    </button>
    {open && children}
  </section>;
}
