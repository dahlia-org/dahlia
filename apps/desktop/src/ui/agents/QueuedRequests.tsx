import { ListOrdered } from "lucide-react";
import type { QueuedRequest, Task } from "../../contract/tasks";
import { ConfirmButton } from "../ConfirmButton";
import { language, translate } from "../language";
import { useDestinationLabel } from "../model-catalog";
import "./queued-requests.css";

type Props={task:Task;items:QueuedRequest[];paused:boolean;busy:boolean;cancel:(runId:string)=>void};

function waitingFor(task:Task,paused:boolean) {
  if (paused || task.hold==="paused") return translate("再開するまで送信しません。");
  if (task.status==="failed" || task.status==="cancelled") return translate("前の依頼が完了していないため、送信を保留しています。");
  if (task.status==="completed" && (task.notice==="question" || task.notice==="suggestion")) {
    return translate("質問への回答や提案の確認が終わるまで待機します。");
  }
  return translate("今の作業が終わり次第、上から順に送ります。");
}

export function QueuedRequests({task,items,paused,busy,cancel}:Props) {
  const modelLabel=useDestinationLabel();
  return <section className="queued-requests" aria-label={translate("送信待ちの追加依頼")}>
    <div><ListOrdered aria-hidden="true"/><strong>{translate("送信待ち · {0} 件",items.length)}</strong>
      <span>{waitingFor(task,paused)}</span></div>
    <ol>{items.map(item=><li key={item.runId}>
      <div><p dir="auto">{item.preview}</p>
        <small><bdi>{modelLabel(item)}</bdi> · <time dateTime={new Date(item.created).toISOString()}>
          {new Date(item.created).toLocaleString(language(),{month:"short",day:"numeric",hour:"2-digit",minute:"2-digit"})}</time></small>
      </div>
      <ConfirmButton disabled={busy} label={translate("送信を取り消す")} accept={()=>cancel(item.runId)}
        message={translate("「{0}」を送信待ちから外します。ほかの依頼はそのままです。",item.preview)}/>
    </li>)}</ol>
  </section>;
}
