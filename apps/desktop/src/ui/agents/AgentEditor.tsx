import { useEffect, useLayoutEffect, useState } from "react";
import { PackageOpen } from "lucide-react";
import { allowsAgentTool } from "../../contract/agent-tools";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import type { ApprovalMode } from "../../contract/tool-review";
import { translate } from "../language";
import { useSkills } from "../Skills";
import { observeWorkspace } from "../workspace-changes";
import { AgentInstructions } from "./AgentInstructions";
import { AgentDockSettings } from "./AgentDockSettings";
import { AgentLanguage } from "./AgentLanguage";
import { AgentMemory } from "./AgentMemory";
import { AgentIdentityFields } from "./AgentIdentityEditor";
import { AutomationModels } from "./AutomationModel";
import { useAutomationDraft } from "./automation-model";
import { EditorDialog } from "../EditorDialog";
import { PackagePolicy, PackageReview } from "./PackageReview";
import { usePackageReview } from "./usePackageReview";
import { WorkerApproval, WorkerTools } from "./WorkerTools";

type Props = {api:Client; changes:EventTarget; focus?:string; close:()=>void; saved:(id:string)=>void; initial:Agent; remove:()=>void;
  panel?:{hold:(draft?:Agent)=>void}};

export function AgentEditor({api, changes, initial, focus, close, saved, remove, panel}: Props) {
  const model = useAutomationDraft(api,changes,initial.id);
  const [agent, setAgent] = useState(initial);
  const [error, setError] = useState("");
  const [profileDirty, setDirty] = useState(false);
  const previous=agent.workerApproval ?? "ask";
  const [approval,setApproval]=useState<ApprovalMode>(previous);
  const workerApprovalEdit=approval===previous ? undefined : {previous,mode:approval};
  const dirty = profileDirty || model.dirty || !!workerApprovalEdit;
  const hold=panel?.hold;
  useLayoutEffect(()=>{
    if (!hold) return;
    setAgent(initial);
    setApproval(initial.workerApproval ?? "ask");
  },[hold,initial]);
  useLayoutEffect(()=>hold?.(dirty ? initial : undefined),[hold,dirty,initial]);
  const showHelp=!panel;
  const {review,loading,prepare,discard}=usePackageReview(api,setError,initial.id);
  const {choices, refresh} = useSkills(api, setError);
  useEffect(() => observeWorkspace(changes, change => { if (change.kind === "skills") refresh(); }), [changes]);
  function edit(fields: Partial<Agent>) {
    setAgent(current => ({...current, ...fields}));
    setDirty(true);
  }
  async function save() {
    if (model.blocked) return;
    try {
      const id = !profileDirty && !model.dirty && workerApprovalEdit
        ? await api.saveWorkerApproval({id:initial.id,...workerApprovalEdit})
        : !profileDirty && model.dirty && !workerApprovalEdit
          ? await api.saveAgentModels({id:initial.id,...model.edits})
          : await api.saveAgent({...agent,...model.edits,workerApprovalEdit});
      if (panel) {
        setDirty(false);
        if (workerApprovalEdit) setAgent(current=>({...current,workerApproval:approval}));
        model.unattended.reset();
        model.intake.reset();
      }
      saved(id);
    } catch (reason) {
      if (model.dirty) model.reload();
      throw reason;
    }
  }
  if (review) return <PackageReview api={api} review={review} exporting saved={saved} close={discard}/>;
  const canRoute=allowsAgentTool(agent.bundle?.tools,"thread_launch");
  const disabled=!agent.name.trim() || !agent.language.trim() || Array.from(agent.memory).length > 8000 || model.blocked;
  const profile=<div className="agent-identity">
    <AgentIdentityFields agent={agent} change={edit}/>
    <AgentLanguage value={agent.language} showHelp={showHelp} change={language=>edit({language})}/>
  </div>;
  const soul=<AgentInstructions text={agent.soul} startEditing={focus==="agent.soul"} update={soul => edit({soul})}/>;
  const skills=<>
      {agent.bundle ? <PackagePolicy {...agent.bundle}/> : (focus==="agent.allowedTools" || focus==="agent.disallowedTools") &&
        <small tabIndex={-1} data-setting={focus}>{translate("この Agent にはパッケージによるツール制限はありません。")}</small>}
      <details className="agent-skill-list">
        <summary>{translate("スキル")} · {agent.skills.length}</summary>
        <small>{translate("対話とタスクの指示に追加します。会議検索の権限や自動実行の設定は変わりません。")}</small>
        {choices.map(({key, label}) => <label key={key}><input type="checkbox" checked={agent.skills.includes(key)}
          onChange={event => edit({skills: event.target.checked ? [...agent.skills, key] : agent.skills.filter(item => item !== key)})}/>{label}</label>)}
      </details>
  </>;
  const automation=<>
      <label data-setting="agent.automation"><input type="checkbox" checked={!agent.paused} onChange={event => edit({paused: !event.target.checked})}/>
        {translate("自動実行を有効にする（待機中のタスクも再開）")}</label>
      {(showHelp || initial.paused) && !agent.paused && allowsAgentTool(agent.bundle?.tools,"inbox_read") && <small>{translate("未対応のイベントは件数だけを自動実行のモデルに通知します。未設定なら会話のモデルを使います。内容の共有と操作は毎回確認します。")}</small>}
      <AutomationModels api={api} draft={model} focus={focus}/>
  </>;
  const workers=<>
      <div className="worker-routing" data-setting="agent.smartRouting" tabIndex={-1}>
        <label><input type="checkbox" disabled={!canRoute} checked={agent.smartRouting!==false} onChange={event=>edit({smartRouting:event.target.checked})}/>
          {translate("モデルのスマートルーティング")}</label>
        <small hidden={canRoute && !showHelp}>{!canRoute ? translate("パッケージの制限により、会話から新しいタスクを依頼できません。")
          : agent.smartRouting!==false ? translate("新しいタスクを任せるとき、会話中の接続からモデルと推論強度を提案します。送信前に確認できます。")
          : translate("新しいタスクにはチャットの既定モデルを使います。")}</small>
      </div>
      <WorkerApproval mode={approval} change={setApproval} showHelp={showHelp || !!workerApprovalEdit || approval==="fullAccess"}/>
      <WorkerTools agent={agent} change={workerDenied => edit({workerDenied})}/>
  </>;
  const memory=<AgentMemory compact={!!panel} api={api} changes={changes} agent={agent} edit={edit} startEditing={focus==="agent.memory"}/>;
  const actions=<div className="package-actions">
        <button type="button" className="quiet" disabled={dirty} onClick={prepare}><PackageOpen/>{loading ? translate("読み込み中…") : translate("パッケージを書き出す…")}</button>
        <button type="button" className="quiet editor-remove" disabled={dirty} onClick={remove}>
          {translate("Agent を削除…")}</button>
      </div>;
  if (panel) return <AgentDockSettings {...{profile,soul,skills,automation,workers,memory,actions,disabled,dirty,save,close,error,loading}}/>;
  return <EditorDialog focus={focus} title={translate("Agent の設定")} submit={translate("Agent を保存")}
    disabled={disabled} busy={loading} dirty={dirty} close={close} save={save} error={error}>
    {profile}{soul}{skills}{automation}{workers}{memory}{actions}
  </EditorDialog>;
}
