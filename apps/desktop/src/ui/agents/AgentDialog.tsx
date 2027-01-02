import { createSignal, onCleanup, Show } from "solid-js";
import { PackageOpen } from "@lucide/solid";
import { avatarFor } from "../../contract/agent-avatar";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { EditorDialog } from "../EditorDialog";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import { AgentFields } from "./AgentFields";
import { AvatarPicker } from "./AvatarPicker";
import { BotModel, createBotModel } from "./BotModel";
import { createPackageReview, PackageReview } from "./PackageReview";
import { NewAgent } from "./NewAgent";

export type AgentEditorTarget="new"|{id:string;action:"identity"|"settings"|"remove"};
type Props={
  api:Parameters<typeof NewAgent>[0]["api"] & Pick<Client,"agentProfile"|"saveAgentIdentity"|"saveAgentModels"|"mySkills"|"removeAgent">;
  changes:EventTarget;target:AgentEditorTarget;close:()=>void;created:(id:string)=>void;removed:(id:string)=>void;
};

export function AgentDialog(props:Props) {
  const {api,changes,target,close}=props;
  if (target==="new") return <NewAgent api={api} changes={changes} close={close} saved={props.created}/>;
  const {id}=target;
  const t=createTranslator();
  const [initial,receive]=createSignal<Agent>();
  const [failure,fail]=createSignal("");
  const request=latestRequest();
  onCleanup(request.cancel);
  function load() {
    return request.run(()=>api.agentProfile({id}),receive,reason=>fail(requestError(reason)));
  }
  void load();
  return <Show when={initial()} keyed fallback={
    <EditorDialog title={t("Bot の設定")} submit={t("再試行")} disabled={!failure()} save={()=>{fail("");return load();}} close={close}>
      {failure() ? <p role="alert">{failure()}</p>:<p role="status">{t("読み込み中…")}</p>}
    </EditorDialog>}>{agent=>{
      const [removing,remove]=createSignal(target.action==="remove");
      return <Show when={!removing()} fallback={
        <Removal agent={agent} api={api} removed={props.removed} close={target.action==="remove" ? close : ()=>remove(false)}/>}>
        <Profile initial={agent} identity={target.action==="identity"} api={api} changes={changes} close={close} remove={()=>remove(true)}/>
      </Show>;
    }}
  </Show>;
}

function Removal(props:Pick<Props,"api"|"close"|"removed"> & {agent:Agent}) {
  const {api,agent,close}=props;
  const t=createTranslator();
  const [trashHome,trash]=createSignal(false);
  return <EditorDialog title={t("「{0}」を削除しますか？",agent.name)} submit={t("Bot を削除")} destructive close={close}
    save={async()=>{
      await api.removeAgent({id:agent.id,revision:agent.revision,trashHome:trashHome()});
      props.removed(agent.id);
    }}>
    <p>{t("オートメーションとタスクは削除されます。会話は個人チャットの保管済み履歴に残ります。")}</p>
    <label><input type="checkbox" checked={trashHome()} onChange={event=>trash(event.currentTarget.checked)}/>
      {t("ホームフォルダもゴミ箱に移す")}</label>
    <small>{t("ホームには役割、メモリー、作業ファイルが含まれます。ファイルを戻しても Bot の設定は復元されません。")}</small>
  </EditorDialog>;
}

function Profile(props:Pick<Props,"api"|"changes"|"close"> & {initial:Agent;identity:boolean;remove:()=>void}) {
  const {api,changes,initial,identity,close}=props;
  const t=createTranslator();
  const packages=createPackageReview(api,initial.id);
  const model=identity ? undefined : createBotModel(api,changes,initial.id);
  const [agent,update]=createSignal(initial);
  const edit=(value:Partial<Agent>)=>update(current=>({...current,...value}));
  const original=avatarFor(initial);
  function dirty() {
    if (!identity) return agent()!==initial || !!model?.edit();
    const {avatar,color}=avatarFor(agent());
    return agent().name.trim()!==initial.name || avatar!==original.avatar || color!==original.color;
  }
  async function save() {
    const {id,name,revision}=agent();
    if (identity) await api.saveAgentIdentity({id,name,revision,...avatarFor(agent())});
    else if (model) {
      const unattended=model.edit();
      try {
        if (agent()===initial) await api.saveAgentModels({id,unattended});
        else await api.saveAgent({...agent(),unattended});
      } catch (reason) {
        if (unattended) model.load();
        throw reason;
      }
    }
    close();
  }
  return <>
  <EditorDialog title={t(identity ? "名前とアイコンを変更":"Bot の設定")} submit={t(identity ? "保存":"Bot を保存")}
    disabled={!dirty() || !agent().name.trim() || !!model?.blocked() || !identity && Array.from(agent().memory).length>8000}
    dirty={dirty()} close={close} save={save}
    actions={!identity && <div class="package-actions">
      <button type="button" class="quiet" disabled={dirty() || !!packages.loading()} onClick={()=>void packages.prepare()}>
        <PackageOpen/>{packages.loading() ? t("読み込み中…"):t("パッケージを書き出す…")}
      </button>
      <button type="button" class="quiet editor-remove" disabled={dirty() || !!packages.loading()} onClick={props.remove}>{t("Bot を削除…")}</button>
    </div>}>
    {packages.error() && <p role="alert">{packages.error()}</p>}
    <div class={identity ? "agent-identity identity-only":"agent-identity"}>
      <AvatarPicker agent={agent()} change={edit}/>
      <label data-setting="agent.name">{t("Bot 名")}
        <input required maxlength={80} aria-label={t("Bot 名")} value={agent().name} onInput={event=>edit({name:event.currentTarget.value})}/>
      </label>
    </div>
    {model && <>
      <BotModel model={model} creating={false}/>
      <AgentFields api={api} changes={changes} agent={agent()} edit={edit} hasModel={!!model.choice()}/>
    </>}
  </EditorDialog>
  <Show when={packages.review()} keyed>{item=><PackageReview api={api} review={item} close={packages.close}/>}</Show>
  </>;
}
