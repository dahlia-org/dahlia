import { useEffect, useState } from "react";
import { BookOpen, Clock, LayoutGrid, MessageCircle } from "lucide-react";
import type { Client } from "../../contract/api";
import { skills } from "../../contract/agents";
import type { ChatDestination } from "../../contract/assistant";
import { useChatCatalog } from "../chat/ChatModel";
import type { ModelChoice } from "../../contract/provider";
import type { ScheduleDraft } from "../../contract/tasks";
import { EditorDialog } from "../EditorDialog";
import { translate } from "../language";
import { destinationLabel, resolveDestination } from "../reasoning";
import { initialSoul, type AgentDraft } from "./agent-draft";
import { useAgentModels } from "./automation-model";
import { AvatarPicker } from "./AvatarPicker";
import { BotModel } from "./BotModel";
import { TemplateSchedules } from "./TemplateSchedules";
import "./new-agent.css";

type Props={api:Client;changes:EventTarget;draft:AgentDraft;browse?:()=>void;close:()=>void;saved:(id:string)=>void};

export function NewAgentDialog({api,changes,draft,browse,close,saved}:Props) {
  const [agent,update]=useState(draft.agent);
  const [description,setDescription]=useState(draft.description);
  const [initialSchedules,select]=useState<ScheduleDraft[]>([]);
  const [greeting,requestGreeting]=useState<ChatDestination>();
  const models=useChatCatalog(api,changes);
  const {catalog}=models;
  const [unattended,chooseAutomatic]=useState<ModelChoice>();
  const model=useAgentModels(api,changes);
  const destination=model.current && !model.failed ? unattended : undefined;
  const accountRevision=model.current?.accountRevision;
  useEffect(()=>requestGreeting(undefined),[destination?.provider,destination?.model,destination?.thinking,accountRevision]);
  async function save() {
    try { saved(await api.saveAgent({...agent,soul:initialSoul(draft,agent.name,description),initialSchedules,greeting,...(unattended && {unattended:{expected:null,choice:unattended}})})); }
    catch (reason) {
      if (greeting) model.reload();
      throw reason;
    }
  }
  return <EditorDialog title={translate("新しい Bot")} focus="agent.name" submit={translate("Bot を作成")} commandEnter
    disabled={!agent.name.trim()} dirty={agent!==draft.agent || description!==draft.description || !!initialSchedules.length || !!greeting || !!unattended} save={save} close={close}
    actions={browse ? <button type="button" className="quiet browse-templates" onClick={browse}><LayoutGrid/>{translate("テンプレート")}</button> : null}>
    <div className="new-agent">
      <div className="agent-identity" data-setting="agent.name">
        <AvatarPicker agent={agent} change={appearance=>update({...agent,...appearance})}/>
        <input required maxLength={80} aria-label={translate("Bot 名")} placeholder={translate("名前")} value={agent.name}
          onChange={event=>update({...agent,name:event.target.value})}/>
      </div>
      <div data-setting="agent.soul">
        <textarea rows={5} aria-label={translate("Bot の目的")} placeholder={translate("何を、どのように手伝う Bot ですか？")}
          value={description} onChange={event=>setDescription(event.target.value)}/>
      </div>
      {catalog && <div data-setting="agent.unattendedModel">
        <BotModel label={translate("モデル")} models={models} value={unattended} empty={translate("未選択")}
          reset={translate("未選択に戻す")} choose={chooseAutomatic}
          help={translate("チャットと自動実行で使います。Bot の設定とチャットのどちらからでも変更できます。")}/>
      </div>}
      <div className="new-agent-options">
        {!!agent.skills.length && <details><summary><BookOpen/>{translate("スキル")} · {agent.skills.length}</summary>
          <ul>{agent.skills.map(skill=><li key={skill}>{translate(skills[skill].name)}</li>)}</ul>
        </details>}
        {!!draft.schedules.length && <details><summary><Clock/>{translate("一緒に追加するオートメーション")} · {initialSchedules.length}/{draft.schedules.length}</summary>
          <TemplateSchedules options={draft.schedules} selected={initialSchedules} change={select}/>
        </details>}
        {destination && <details><summary><MessageCircle/>{translate("最初のメッセージ")}</summary>
          <div className="agent-greeting">
            <label><input type="checkbox" disabled={!resolveDestination(destination,catalog)} checked={!!greeting} onChange={event=>requestGreeting(event.target.checked ? {...destination,accountRevision} : undefined)}/>
              {translate("最初のメッセージを依頼する")}</label>
            <small>{translate("名前と SOUL.md だけを {0} に送ります。録音中は待機し、先に話しかけると取り消します。",destinationLabel(destination,catalog))}</small>
          </div>
        </details>}
      </div>
    </div>
  </EditorDialog>;
}
