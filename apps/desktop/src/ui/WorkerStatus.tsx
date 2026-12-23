import { useEffect, useState } from "react";
import { CheckCheck, CircleCheck, Clock3, CornerUpLeft, MessagesSquare } from "lucide-react";
import type { Client } from "../contract/api";
import { workerActive, workerSettled, type ResolutionChange, type WorkerThread } from "../contract/tasks";
import { requestError, translate } from "./language";
import { TaskResolutionPicker } from "./agents/TaskResolutionPicker";

type Props = {api: Pick<Client,"changeTask"|"moveWorker"|"resolveTask">; agent: string; worker: WorkerThread; disabled: boolean; latest: boolean};

export function WorkerStatus({api, agent, worker, disabled, latest}: Props) {
  const {id, revision, placement, notice, seen} = worker;
  const active = workerActive(worker);
  const settled = workerSettled(worker);
  const settling = active && placement === "settling";
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    if (!latest || active || seen || notice === "question" || notice === "suggestion") return;
    function markRead() {
      if (document.hidden) return;
      document.removeEventListener("visibilitychange", markRead);
      void api.changeTask({agent, id, revision, action:"seen"}).catch(reason => setError(String(reason)));
    }
    document.addEventListener("visibilitychange", markRead);
    markRead();
    return () => document.removeEventListener("visibilitychange", markRead);
  }, [api, agent, id, revision, active, seen, notice, latest]);
  async function change(resolution?:ResolutionChange) {
    setSaving(true);
    setError("");
    try {
      if (resolution) await api.resolveTask(resolution);
      else await api.moveWorker({agent, id, revision, placement, settled:!settled && !settling});
    } catch (reason) { setError(requestError(reason)); }
    finally { setSaving(false); }
  }
  return <div className="worker-status" data-settled={settled}>
    {settled ? <><CheckCheck/>{translate("対応済み")}</> : active ? <><Clock3/>{settling ? translate("終了後に対応済みへ移動")
      : worker.status === "pending" ? translate("待機中") : translate("実行中")}</> : <><MessagesSquare/>{translate("タスクの会話")}</>}
    <TaskResolutionPicker worker={worker} agent={agent} disabled={saving || disabled} change={change}/>
    <button className="quiet" onClick={()=>change()} disabled={saving || disabled}>
      {settled || settling ? <><CornerUpLeft/>{settling ? translate("移動を取り消す") : translate("チャットに戻す")}</>
        : <><CircleCheck/>{translate("対応済みにする")}</>}
    </button>
    {error && <span role="alert">{error}</span>}
  </div>;
}
