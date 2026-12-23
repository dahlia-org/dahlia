import { ChevronDown, CircleCheck, CircleDashed, CircleMinus } from "lucide-react";
import { workerActive, type ResolutionChange, type WorkerThread } from "../../contract/tasks";
import { translate } from "../language";

type Props = {agent:string; worker:WorkerThread; disabled:boolean; change:(input:ResolutionChange)=>void};

export function TaskResolutionPicker({agent,worker,disabled,change}:Props) {
  const {id,status,revision,placement,resolution}=worker;
  const Icon=resolution==="done" ? CircleCheck : resolution==="dismissed" ? CircleMinus : CircleDashed;
  const label=translate(resolution==="done" ? "完了" : resolution==="dismissed" ? "見送り済み" : "タスクを整理");
  return <label className="task-resolution" data-resolution={resolution ?? "open"} data-disabled={disabled}
    aria-description={workerActive(worker) ? translate("実行は中止せず、終了後に会話を対応済みに移します。未読や質問・提案はそのままです。") : label}>
    <Icon aria-hidden="true"/>{label}<ChevronDown aria-hidden="true"/>
    <select aria-label={label} disabled={disabled} value={resolution ?? ""} onChange={event=>{
      const value=event.target.value;
      if (value==="done" || value==="dismissed" || value==="") {
        change({agent,id,status,revision,placement,expected:resolution,resolution:value || null});
      }
    }}>
      <option disabled value={resolution ?? ""}>{label}</option>
      {resolution ? <option value="">{translate("タスクを再開")}</option> : <>
        <option value="done">{translate("タスクを完了にする")}</option>
        <option value="dismissed">{translate("タスクを見送りにする")}</option>
      </>}
    </select>
  </label>;
}
