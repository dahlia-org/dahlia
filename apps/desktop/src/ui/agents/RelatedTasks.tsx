import { ArrowUpRight, ListTree } from "lucide-react";
import type { RelatedTask } from "../../contract/tasks";
import { translate } from "../language";
import "./related-tasks.css";

type Props = {items?:RelatedTask[]; open?:(thread:string)=>void};

export function RelatedTasks({items,open}:Props) {
  if (!items?.length) return null;
  const label=translate("関連タスクの候補");
  return <div className="signal-tasks" role="group" aria-label={label}>
    <small><ListTree aria-hidden="true"/>{label}</small>
    {items.map(({id,title,thread})=>open ?
      <button key={id} className="quiet" onClick={()=>open(thread)} aria-description={title}>
        <bdi>{title}</bdi><ArrowUpRight aria-hidden="true"/>
      </button> : <bdi key={id}>{title}</bdi>)}
  </div>;
}
