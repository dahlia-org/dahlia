import { BookOpen, Brain, CalendarClock, ChevronRight, FolderOpen, PackageOpen, RefreshCw, Shield, Smile, Wrench } from "@lucide/solid";
import { createEffect, createSignal, For, onCleanup, Show, untrack, useContext } from "solid-js";
import type { Agent } from "../../contract/assistant";
import type { Client } from "../../contract/api";
import { requestError, translate } from "../language-core";
import { createTranslator } from "../language";
import { ApprovalPicker, BotApproval } from "../chat/ApprovalPicker";
import { createPackageReview, PackageReview, type PackageAPI } from "./PackageReview";
import { Automation, Dreaming, Instructions, Routing, WorkerTools } from "./AgentFields";
import { AvatarPicker } from "./AvatarPicker";
import { BotModel, createBotModel } from "./BotModel";
import { inboxQuery } from "./inbox-query";
import "./agent-dock-settings.css";

const details={schedules:CalendarClock,Soul:Smile,Memory:Brain,skills:BookOpen,tools:Wrench};
export type Detail=keyof typeof details;
export function detailLabel(page:Detail) {
  return page==="Soul" || page==="Memory" ? page : translate(page==="skills" ? "スキル" : page==="tools" ? "ツール" : "オートメーション");
}

type Props={
  api:PackageAPI & Pick<Client,"agentProfile"|"agentSkills"|"openAgentSkills"|"saveAgent"|"saveAgentModels"|"agentModels"|"models">;
  id:string;changes:EventTarget;page:"settings"|Exclude<Detail,"schedules">;open:(page:Detail)=>void;ready:()=>void;remove:()=>void;
};

function FolderSkills(props:Pick<Props,"api"|"id"|"changes"> & {name:string}) {
  const {api,id,changes}=props;
  const list=inboxQuery(changes,()=>api.agentSkills({id}),event=>event.kind==="skills" || event.kind==="agents" && (!event.id || event.id===id));
  list.watch();
  const [error,fail]=createSignal("");
  window.addEventListener("focus",list.refresh);
  onCleanup(()=>window.removeEventListener("focus",list.refresh));
  return <>
    <section class="folder-skills">
      <div><FolderOpen/><bdi>{props.name}</bdi>
        <button type="button" class="quiet" aria-label={translate("一覧を更新")} onClick={list.refresh}><RefreshCw/></button>
      </div>
      {list.data()?.items.length===0 && <small>{translate("スキルはありません。")}</small>}
      <For each={list.data()?.items ?? []}>{item=><div><code>{item.name}</code><small>{item.description}</small></div>}</For>
      <small class="skill-path">{list.data()?.path}</small>
      <button type="button" class="quiet" onClick={()=>{fail("");void api.openAgentSkills({id}).catch(reason=>fail(requestError(reason)));}}>
        <FolderOpen/>{translate("Finder で開く")}
      </button>
    </section>
    <small>{translate("各フォルダの SKILL.md をチャットとタスクの指示に追加します。")}</small>
    {!!list.data()?.skipped.length && <small role="alert">{translate("読み込めなかった項目：{0}",list.data()!.skipped.join("、"))}</small>}
    {(error() || list.error()) && <small role="alert">{error() || list.error()}</small>}
  </>;
}

export function AgentDockSettings(props:Props) {
  const {id,api,changes}=props;
  const t=createTranslator();
  const approval=useContext(BotApproval);
  const packages=createPackageReview(api,id);
  function detail(page:Detail) {
    const Icon=details[page];
    return <button type="button" class={page==="schedules" ? "quiet schedule-link":"quiet"} data-detail={page}
      onClick={()=>props.open(page)}><Icon/>{detailLabel(page)}<ChevronRight/></button>;
  }
  const profile=inboxQuery(changes,()=>api.agentProfile({id}),event=>event.kind==="agents" && (!event.id || event.id===id));
  profile.watch();
  createEffect(()=>!!profile.data(),ready=>{if (ready) props.ready();});
  const model=createBotModel(api,changes,id);
  const [draft,update]=createSignal<Agent>();
  const [saving,busy]=createSignal(false);
  const [typing,type]=createSignal(false);
  const [failure,fail]=createSignal("");
  const agent=()=>draft() ?? profile.data()!;
  const dirty=()=>!!draft() || !!model.edit();
  const valid=()=>!!agent()?.name.trim() && Array.from(agent().memory).length<=8000 && !model.blocked();
  function edit(value:Partial<Agent>) {
    update({...agent(),...value});
    fail("");
  }
  function reset() {
    update(undefined);model.reset();fail("");type(false);
  }
  let pending=false;
  async function save() {
    if (pending || !dirty() || !valid()) return;
    const target=document.activeElement;
    pending=true;busy(true);
    try {
      const unattended=model.edit();
      if (draft()) await api.saveAgent({...agent(),unattended});
      else await api.saveAgentModels({id,unattended});
      reset();
      profile.refresh();
      if (unattended) model.savedEdit(unattended);
    } catch (reason) {
      fail(requestError(reason));
      if (model.edit()) model.load();
    } finally {
      pending=false;busy(false);
      queueMicrotask(()=>{
        if (document.activeElement===document.body && target instanceof HTMLElement && target.isConnected) target.focus({preventScroll:true});
      });
    }
  }
  createEffect(()=>dirty() && !typing() && !saving() && !failure() && valid(),ready=>{if (ready) void untrack(save);});
  return <>
    {profile.error() && <p role="alert">{profile.error()} <button onClick={profile.refresh}>{t("再試行")}</button></p>}
    <form class="details agent-panel-settings" aria-label={t("Bot の設定")} data-unsaved={dirty() || saving() || undefined}
      onFocusIn={event=>type((event.target as Element).matches("textarea,input:not([type]),input[type=text]"))}
      onFocusOut={()=>type(false)} onSubmit={event=>{event.preventDefault();void save();}}>
      <fieldset class="editor-fields" disabled={saving() || !!packages.loading() || !!profile.error() && !dirty()}>
        <Show when={!!profile.data()} fallback={!profile.error() && <small role="status">{t("読み込み中…")}</small>}>
          <Show when={props.page==="settings"}>
            <section><div class="agent-identity">
              <AvatarPicker agent={agent()} change={edit}/>
              <label data-setting="agent.name">{t("Bot 名")}
                <input required maxlength={80} aria-label={t("Bot 名")} value={agent().name} onInput={event=>edit({name:event.currentTarget.value})}/>
              </label>
            </div></section>
            <h3>{t("エージェント")}</h3>
            <section class="agent-options">
              <BotModel model={model} creating={false}/>
              <div class="agent-permission"><Shield/>{t("権限レベル")}
                <Show when={approval?.[0]()} keyed fallback={<small>{t("直接のチャットで変更")}</small>}>
                  {controls=><ApprovalPicker mode={controls.mode} disabled={controls.disabled} change={controls.change} openReview={controls.openReview}/>}
                </Show>
              </div>
              <Routing agent={agent()} edit={edit}/>
            </section>
            <h3>{t("スケジュール")}</h3>
            <section class="agent-options">
              <Automation agent={agent()} edit={edit}/>
              {detail("schedules")}
            </section>
            <h3>{t("ソウルとメモリー")}</h3>
            <section class="agent-files">
              {detail("Soul")}{detail("Memory")}
              <Dreaming agent={agent()} edit={edit} hasModel={!!model.choice()}/>
            </section>
            <h3>{t("スキルとツール")}</h3>
            <section class="agent-files">{detail("skills")}{detail("tools")}</section>
            <div class="package-actions">
              <button type="button" class="quiet" disabled={dirty()} onClick={()=>void packages.prepare()}>
                <PackageOpen/>{packages.loading() ? t("読み込み中…"):t("パッケージを書き出す…")}
              </button>
              <button type="button" class="quiet editor-remove" disabled={dirty()} onClick={props.remove}>{t("Bot を削除…")}</button>
            </div>
            {packages.error() && <p role="alert">{packages.error()}</p>}
          </Show>
          {props.page==="Soul" && <Instructions text={agent().soul} update={soul=>edit({soul})}/>}
          {props.page==="Memory" && <Instructions memory text={agent().memory} update={memory=>edit({memory})}/>}
          {props.page==="tools" && <WorkerTools agent={agent()} edit={edit}/>}
          {props.page==="skills" && <FolderSkills api={api} changes={changes} id={id} name={agent().name}/>}
        </Show>
      </fieldset>
      {dirty() && <div class="panel-save" data-edit-actions tabindex={-1}>
        {failure() && <p role="alert">{failure()}</p>}
        <small>{t(saving() ? "保存中":"未保存")}</small>
        <button type="button" disabled={saving()} onMouseDown={event=>event.preventDefault()} onClick={reset}>{t("キャンセル")}</button>
        {failure() && <button class="primary" disabled={!valid() || saving()}>{t("再試行")}</button>}
      </div>}
    </form>
    <Show when={packages.review()} keyed>{item=><PackageReview api={api} review={item} close={packages.close}/>}</Show>
  </>;
}
