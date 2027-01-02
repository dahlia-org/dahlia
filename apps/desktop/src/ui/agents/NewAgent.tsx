import { ArrowRight, BookOpen, CalendarClock, Clock, FileText, FolderOpen, Link2, LayoutGrid, ShieldCheck, X } from "@lucide/solid";
import { createEffect, createSignal, Show, untrack } from "solid-js";
import { workerMeetingTools } from "../../contract/agent-tools";
import { skills, templates } from "../../contract/agents";
import type { Client } from "../../contract/api";
import type { ScheduleDraft } from "../../contract/tasks";
import { clickedBackdrop } from "../dialog-backdrop";
import { EditorDialog } from "../EditorDialog";
import { createLanguage, createTranslator } from "../language";
import { meetingAccessLabels } from "../meeting-access";
import { AgentAvatar } from "./AgentAvatar";
import { AvatarPicker } from "./AvatarPicker";
import { initialSoul, newAgentDraft, type Template } from "./agent-draft";
import { BotModel, createBotModel } from "./BotModel";
import { createPackageReview, PackageReview, TemplateSchedules, type PackageAPI } from "./PackageReview";
import { scheduleLabel, sharingScope } from "./schedule-options";
import "./agent-gallery.css";
import "./new-agent.css";

type Props={
  api:PackageAPI & Pick<Client,"saveAgent"|"agentModels"|"models">;changes:EventTarget;close:()=>void;saved:(id:string)=>void;
};

export function NewAgent(props:Props & {template?:Template}) {
  const {api,changes}=props;
  const t=createTranslator();
  const draft=untrack(()=>newAgentDraft(props.template));
  const [agent,update]=createSignal(draft.agent);
  const [description,describe]=createSignal(draft.description);
  const [schedules,select]=createSignal<ScheduleDraft[]>([]);
  const [gallery,browse]=createSignal(false);
  const [template,choose]=createSignal<Template>();
  const model=createBotModel(api,changes);
  const dirty=()=>agent()!==draft.agent || description()!==draft.description || !!schedules().length || !!model.edit();
  async function save() {
    const value=agent();
    try {
      const id=await api.saveAgent({...value,soul:initialSoul(draft,value.name,description()),initialSchedules:schedules(),
        greeting:model.greeting(),unattended:model.edit()});
      props.saved(id);
    } catch (reason) {
      model.greet(undefined);model.load();throw reason;
    }
  }
  return <>
    <EditorDialog title={t("新しい Bot")} submit={t("Bot を作成")} commandEnter save={save} close={props.close}
      disabled={!agent().name.trim() || model.blocked()} dirty={dirty()}
      actions={!props.template && <button type="button" class="quiet browse-templates" onClick={()=>browse(true)}><LayoutGrid/>{t("テンプレート")}</button>}>
      <div class="new-agent">
        <div class="agent-identity" data-setting="agent.name">
          <AvatarPicker agent={agent()} change={appearance=>update(value=>({...value,...appearance}))}/>
          <input required maxlength={80} aria-label={t("Bot 名")} placeholder={t("名前")} value={agent().name}
            onInput={event=>update({...agent(),name:event.currentTarget.value})}/>
        </div>
        <textarea data-setting="agent.soul" rows={5} aria-label={t("Bot の目的")} placeholder={t("何を、どのように手伝う Bot ですか？")}
          value={description()} onInput={event=>describe(event.currentTarget.value)}/>
        <BotModel model={model} creating/>
        <div class="new-agent-options">
          {!!draft.agent.skills.length && <details><summary><BookOpen/>{t("スキル")} · {draft.agent.skills.length}</summary>
            <ul>{draft.agent.skills.map(key=><li>{t(skills[key].name)}</li>)}</ul>
          </details>}
          {!!draft.schedules.length && <details><summary><Clock/>{t("一緒に追加するオートメーション")} · {schedules().length}/{draft.schedules.length}</summary>
            <TemplateSchedules options={draft.schedules} selected={schedules()} change={select}/>
          </details>}
        </div>
      </div>
    </EditorDialog>
    <Show when={gallery()}><Gallery api={api} saved={props.saved} close={()=>browse(false)} choose={choose}/></Show>
    <Show when={template()} keyed>{item=>
      <NewAgent api={api} changes={changes} template={item} saved={props.saved} close={()=>choose(undefined)}/>}
    </Show>
  </>;
}

function Gallery(props:Pick<Props,"api"|"saved"> & {close:()=>void;choose:(template:Template)=>void}) {
  const t=createTranslator(),language=createLanguage();
  const [url,enter]=createSignal("");
  const {prepare,review,error,loading,close}=createPackageReview(props.api);
  function dismiss() {if (loading()!=="local") props.close();}
  const [selected,select]=createSignal<Template>(templates[0]);
  let dialog!:HTMLDialogElement;
  createEffect(()=>true,()=>{
    dialog.showModal();
    dialog.querySelector<HTMLInputElement>("input:checked")?.focus({preventScroll:true});
    return ()=>dialog.close();
  });
  return <>
  <dialog ref={dialog} aria-busy={loading() ? "true":"false"} class="agent-gallery" aria-label="Dahlia Bots"
    onClick={event=>{if (clickedBackdrop(event)) dismiss();}} onCancel={event=>{event.preventDefault();dismiss();}}>
    <div class="gallery-content">
      <div class="gallery-heading"><h2>Dahlia Bots</h2>
        <button disabled={!!loading()} onClick={()=>void prepare()}><FolderOpen/>{loading() ? t("読み込み中…"):t("パッケージを読み込む…")}</button>
        <button aria-label={t("閉じる")} disabled={loading()==="local"} onClick={dismiss}><X/></button>
      </div>
      <form class="gallery-url" onSubmit={event=>{event.preventDefault();if (url().trim()) void prepare(url().trim());}}>
        <Link2 aria-hidden="true"/>
        <input type="url" value={url()} disabled={!!loading()} placeholder="https://share.orca.dev/bots/share/…" aria-label={t("Bot の URL")}
          aria-description={t("Orca Bots の共有リンク、または .tar.gz・JSON の URL")} onInput={event=>enter(event.currentTarget.value)}/>
        <button type="submit" disabled={!!loading() || !url().trim()}>{t("URL から読み込む")}</button>
      </form>
      {error() && <p role="alert">{error()}</p>}
      <div class="gallery-columns">
        <div class="agent-templates" role="radiogroup" aria-label={t("テンプレート")}>
          {templates.map(item=><label>
            <input type="radio" name="agent-template" disabled={!!loading()} value={item.name} checked={selected()===item} onChange={()=>select(item)}/>
            <AgentAvatar agent={{id:"",...item}}/><span><b>{item.name}</b><small>{t(item.purpose)}</small></span>
          </label>)}
        </div>
        <div class="gallery-preview">
          <Show when={selected()} keyed>{item=>
            <section class="template-preview" tabindex={0} aria-label={item.name}>
              <div class="template-intro"><AgentAvatar agent={{id:"",...item}}/><div><h3>{item.name}</h3><p>{t(item.purpose)}</p></div></div>
              <ul class="template-skills" aria-label={t("スキル")}>{item.skills.map(key=><li>{t(skills[key].name)}</li>)}</ul>
              <h4><FileText/>{t("仕事の進め方")}</h4><p>{t(item.instructions)}</p>
              <h4><CalendarClock/>{t("オートメーションの候補")}</h4>
              {item.schedules.length ? <>
                <small>{t("選んだオートメーションだけを停止状態で追加します。")}</small>
                {item.schedules.map(option=><div class="template-trigger">
                  <b>{(language(),scheduleLabel(option))}</b><p>{t(option.prompt)}</p><small>{(language(),sharingScope(option.trigger))}</small>
                </div>)}
              </> : <p>{t("オートメーションはありません。作成後に追加できます。")}</p>}
              <h4><ShieldCheck/>{t("Bot のツール")}</h4>
              <small>{t("チャットとタスクで利用できる範囲です。録音イベントでは対象の会議だけを参照できます。全会議の検索には別途許可が必要です。")}</small>
              <ul class="template-access">{workerMeetingTools().map(name=><li>{t(meetingAccessLabels[name])}</li>)}</ul>
            </section>}
          </Show>
          <div class="gallery-actions"><small>{t("次の画面で名前と目的を編集できます。")}</small>
            <button type="button" disabled={!!loading()} onClick={()=>props.choose(selected())}>{t("テンプレートを使う")}<ArrowRight/></button>
          </div>
        </div>
      </div>
    </div>
  </dialog>
  <Show when={review()} keyed>{item=><PackageReview api={props.api} review={item} close={close} saved={props.saved}/>}</Show>
  </>;
}
