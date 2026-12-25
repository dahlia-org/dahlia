import { useEffect, useState } from "react";
import { BookOpen, Clock, LayoutGrid, MessageCircle } from "lucide-react";
import type { Client } from "../../contract/api";
import { skills } from "../../contract/agents";
import type { ChatDestination } from "../../contract/assistant";
import { sameModel } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import type { ScheduleDraft } from "../../contract/tasks";
import { EditorDialog } from "../EditorDialog";
import { translate } from "../language";
import { ModelField } from "../ModelField";
import { modelLabel } from "../reasoning";
import type { AgentDraft } from "./agent-draft";
import { useAgentModels } from "./automation-model";
import { AvatarPicker } from "./AvatarPicker";
import { TemplateSchedules } from "./TemplateSchedules";
import "./new-agent.css";

type Props={api:Client;changes:EventTarget;draft:AgentDraft;browse?:()=>void;close:()=>void;saved:(id:string)=>void};

export function NewAgentDialog({api,changes,draft,browse,close,saved}:Props) {
  const [agent,update]=useState(draft.agent);
  const [initialSchedules,select]=useState<ScheduleDraft[]>([]);
  const [greeting,requestGreeting]=useState<ChatDestination>();
  const [catalog,receive]=useState<ModelOption[]>();
  const [automatic,chooseAutomatic]=useState<ModelChoice|null>();
  const model=useAgentModels(api,changes);
  const destination=model.failed ? null : model.current?.defaultModel;
  const accountRevision=model.current?.accountRevision;
  const unattended=automatic!==undefined ? automatic
    : destination && catalog?.some(item=>!item.hidden && sameModel(item,destination)) ? {provider:destination.provider,model:destination.model} : null;
  useEffect(()=>requestGreeting(undefined),[destination?.provider,destination?.model,accountRevision]);
  useEffect(()=>{
    let cancelled=false;
    void api.models({}).catch(()=>[]).then(models=>{if (!cancelled) receive(models);});
    return ()=>{cancelled=true;};
  },[api,accountRevision]);
  async function save() {
    try { saved(await api.saveAgent({...agent,initialSchedules,greeting,...(unattended && {unattended:{expected:null,choice:unattended}})})); }
    catch (reason) {
      if (greeting) model.reload();
      throw reason;
    }
  }
  return <EditorDialog title={translate("新しい Agent")} focus="agent.name" submit={translate("Agent を作成")} commandEnter
    disabled={!agent.name.trim()} dirty={agent!==draft.agent || !!initialSchedules.length || !!greeting || automatic!==undefined} save={save} close={close}
    actions={browse ? <button type="button" className="quiet browse-templates" onClick={browse}><LayoutGrid/>{translate("テンプレート")}</button> : null}>
    <div className="new-agent">
      <div className="agent-identity" data-setting="agent.name">
        <AvatarPicker agent={agent} change={appearance=>update({...agent,...appearance})}/>
        <input required maxLength={80} aria-label={translate("Agent 名")} placeholder={translate("名前")} value={agent.name}
          onChange={event=>update({...agent,name:event.target.value})}/>
      </div>
      <div data-setting="agent.soul">
        <textarea rows={5} aria-label={translate("役割と指示（SOUL.md）")} placeholder={translate("何を、どのように手伝う Agent ですか？")}
          value={agent.soul} onChange={event=>update({...agent,soul:event.target.value})}/>
      </div>
      {catalog && <div data-setting="agent.unattendedModel">
        <ModelField label={translate("自動実行のモデル")} choices={catalog} value={unattended ?? undefined} empty={translate("未選択")}
          onChange={item=>chooseAutomatic(item ? {provider:item.provider,model:item.model} : null)}/>
        <small>{translate("予定・録音イベント・リマインダーで使います。あとから Agent の設定で変更できます。")}</small>
      </div>}
      <div className="new-agent-options">
        {!!agent.skills.length && <details><summary><BookOpen/>{translate("スキル")} · {agent.skills.length}</summary>
          <ul>{agent.skills.map(skill=><li key={skill}>{translate(skills[skill].name)}</li>)}</ul>
        </details>}
        {!!draft.schedules.length && <details><summary><Clock/>{translate("一緒に追加する予定")} · {initialSchedules.length}/{draft.schedules.length}</summary>
          <TemplateSchedules options={draft.schedules} selected={initialSchedules} change={select}/>
        </details>}
        {destination && <details><summary><MessageCircle/>{translate("最初のメッセージ")}</summary>
          <div className="agent-greeting">
            <label><input type="checkbox" checked={!!greeting} onChange={event=>requestGreeting(event.target.checked ? {...destination,accountRevision} : undefined)}/>
              {translate("最初のメッセージを依頼する")}</label>
            <small>{translate("名前と役割だけを {0} に送ります。録音中は待機し、先に話しかけると取り消します。",modelLabel(destination))}</small>
          </div>
        </details>}
      </div>
    </div>
  </EditorDialog>;
}
