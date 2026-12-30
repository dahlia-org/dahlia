import { useContext, useEffect, useLayoutEffect, useState } from "react";
import { CalendarClock, ChevronRight, PackageOpen, Shield } from "lucide-react";
import { chatToolPolicy, allowsAgentTool } from "../../contract/agent-tools";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { translate } from "../language";
import { useSkills } from "../Skills";
import { observeWorkspace } from "../workspace-changes";
import { AgentInstructions } from "./AgentInstructions";
import { ApprovalPanel, ApprovalPicker } from "../chat/ApprovalPicker";
import { AgentDockSettings, type SettingsNavigation } from "./AgentDockSettings";
import { FolderSkills } from "./FolderSkills";
import { AgentDreaming, AgentMemory } from "./AgentMemory";
import { AgentIdentityFields } from "./AgentIdentityEditor";
import { AutomationModels } from "./AutomationModel";
import { useAutomationDraft } from "./automation-model";
import { EditorDialog } from "../EditorDialog";
import { PackagePolicy, PackageReview } from "./PackageReview";
import { usePackageReview } from "./usePackageReview";
import { WorkerTools } from "./WorkerTools";

type Props = {api:Client; changes:EventTarget; focus?:string; close:()=>void; saved:(id:string)=>void; initial:Agent; remove:()=>void;
  panel?:SettingsNavigation & {hold:(draft?:Agent)=>void}};

export function AgentEditor({api, changes, initial, focus, close, saved, remove, panel}: Props) {
  const approval=useContext(ApprovalPanel)?.[0];
  const model = useAutomationDraft(api,changes,initial.id);
  const [agent, setAgent] = useState(initial);
  const [error, setError] = useState("");
  const [profileDirty, setDirty] = useState(false);
  const dirty = profileDirty || model.dirty;
  const hold=panel?.hold;
  useLayoutEffect(()=>{
    if (!hold) return;
    setAgent(initial);
  },[hold,initial]);
  useLayoutEffect(()=>hold?.(dirty ? initial : undefined),[hold,dirty,initial]);
  const showHelp=!panel;
  const {review,loading,prepare,discard}=usePackageReview(api,setError,initial.id);
  function edit(fields: Partial<Agent>) {
    setAgent(current => ({...current, ...fields}));
    setDirty(true);
  }
  async function save() {
    if (model.blocked) return;
    try {
      const id = !profileDirty && model.dirty
        ? await api.saveAgentModels({id:initial.id,...model.edits})
        : await api.saveAgent({...agent,...model.edits});
      if (panel) {
        setDirty(false);
        model.acceptSaved();
      }
      saved(id);
    } catch (reason) {
      if (model.dirty) model.reload();
      throw reason;
    }
  }
  if (review) return <PackageReview api={api} review={review} exporting saved={saved} close={discard}/>;
  const canRoute=allowsAgentTool(chatToolPolicy(agent),"thread_launch");
  const disabled=!agent.name.trim() || Array.from(agent.memory).length > 8000 || model.blocked;
  const identity=<div className="agent-identity">
    <AgentIdentityFields agent={agent} change={edit}/>
  </div>;
  const modelOptions=<>
    <AutomationModels api={api} changes={changes} draft={model} focus={focus}/>
    {panel && <div className="agent-permission">
      <Shield aria-hidden/>{translate("権限レベル")}
      {approval ? <ApprovalPicker panel {...approval}/> : <small>{translate("直接のチャットで変更")}</small>}
    </div>}
    <div className="worker-routing" data-setting="agent.smartRouting" tabIndex={-1}>
      <label><input type="checkbox" disabled={!canRoute} checked={agent.smartRouting!==false} onChange={event=>edit({smartRouting:event.target.checked})}/>
        {panel ? translate("タスクに合うモデルを提案") : translate("モデルのスマートルーティング")}</label>
      <small hidden={canRoute && !showHelp}>{!canRoute ? translate("ツールの制限により、会話から新しいタスクを依頼できません。")
        : agent.smartRouting!==false ? translate("新しいタスクに合うモデルと推論強度を提案します。Databricks では他のワークスペースも候補になり、ホスト名とサービス名を会話中のモデルに送ります。依頼先は送信前に確認できます。")
        : translate("新しいタスクには手動タスクのモデルを使います。")}</small>
    </div>
  </>;
  const soul=<AgentInstructions text={agent.soul} startEditing={focus==="agent.soul"} update={soul => edit({soul})}/>;
  const automation=<>
      <label data-setting="agent.automation"><input type="checkbox" checked={!agent.paused} onChange={event => edit({paused: !event.target.checked})}/>
        {panel ? translate("自動実行を有効にする") : translate("自動実行を有効にする（待機中のタスクも再開）")}</label>
      {panel && agent.paused && <small>{translate("有効にすると、待機中のタスクも再開します。")}</small>}
      {(showHelp || initial.paused) && !agent.paused && allowsAgentTool(chatToolPolicy(agent),"inbox_read") && <small>{translate("未対応のイベントは件数だけを Bot のモデルに通知します。内容の共有と操作は毎回確認します。")}</small>}
      {panel && <>
        <button type="button" className="quiet schedule-link" data-detail="schedules" onClick={()=>panel.open("schedules")}>
          <CalendarClock aria-hidden/>{translate("オートメーション")}<ChevronRight aria-hidden/>
        </button>
      </>}
  </>;
  const tools=<WorkerTools agent={agent} open={panel?.page==="settings" ? ()=>panel.open("tools") : undefined} change={workerDenied => edit({workerDenied})}/>;
  const unattended=model.unattended.edit ? model.unattended.edit.choice : model.current?.unattended;
  const dreaming=<AgentDreaming panel={!!panel} hasModel={!!unattended} agent={agent} edit={edit}/>;
  const memory=<AgentMemory compact={!!panel} agent={agent} edit={edit} startEditing={focus==="agent.memory"}/>;
  const actions=<div className="package-actions">
        <button type="button" className="quiet" disabled={dirty} onClick={()=>prepare()}><PackageOpen/>{loading ? translate("読み込み中…") : translate("パッケージを書き出す…")}</button>
        <button type="button" className="quiet editor-remove" disabled={dirty} onClick={remove}>
          {translate("Bot を削除…")}</button>
      </div>;
  if (panel) return <AgentDockSettings page={panel.page} open={panel.open}
    skills={<FolderSkills api={api} id={initial.id} name={initial.name} detail={panel.page==="skills"} open={()=>panel.open("skills")}/>}
    {...{identity,modelOptions,soul,automation,tools,dreaming,memory,actions,disabled,dirty,save,close,error,loading}}/>;
  return <EditorDialog focus={focus} title={translate("Bot の設定")} submit={translate("Bot を保存")}
    disabled={disabled} busy={loading} dirty={dirty} close={close} save={save} error={error}>
    {identity}{modelOptions}{soul}<AgentSkills {...{api,changes,focus,agent,edit,setError}}/>{tools}{automation}{dreaming}{memory}{actions}
  </EditorDialog>;
}

function AgentSkills({api,changes,focus,agent,edit,setError}:Pick<Props,"api"|"changes"|"focus"> & {
  agent:Agent; edit:(fields:Partial<Agent>)=>void; setError:(message:string)=>void;
}) {
  const {choices, refresh} = useSkills(api, setError);
  useEffect(() => observeWorkspace(changes, change => { if (change.kind === "skills") refresh(); }), [changes]);
  const help=<small>{translate("対話とタスクの指示に追加します。会議検索の権限や自動実行の設定は変わりません。")}</small>;
  const row=({key,label}:typeof choices[number])=><label key={key}>
    <input type="checkbox" checked={agent.skills.includes(key)}
      onChange={event=>edit({skills:event.target.checked ? [...agent.skills,key] : agent.skills.filter(item=>item!==key)})}/>
    <span>{label}</span>
  </label>;
  return <>
      {agent.bundle ? <PackagePolicy {...agent.bundle}/> : (focus==="agent.allowedTools" || focus==="agent.disallowedTools") &&
        <small tabIndex={-1} data-setting={focus}>{translate("この Bot にはパッケージによるツール制限はありません。")}</small>}
      <details className="agent-skill-list">
        <summary>{translate("スキル")} · {agent.skills.length}</summary>
        {help}{choices.map(row)}
      </details>
  </>;
}
