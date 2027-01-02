import { createSignal, onCleanup, Show, untrack } from "solid-js";
import type { SkillDraft } from "../contract/agents";
import type { Client } from "../contract/api";
import { requestError } from "./language-core";
import { createTranslator } from "./language";

type Props={initial:SkillDraft;api:Pick<Client,"saveSkill">;done:(saved:boolean)=>void;
  history?:Client["skillVersion"];locked?:boolean;pinned?:boolean};

export function SkillEditor(props:Props) {
  const t=createTranslator();
  const initial=untrack(()=>props.initial);
  const [draft,edit]=createSignal(initial);
  const [version,choose]=createSignal(initial.revision);
  const [error,fail]=createSignal("");
  const [saving,save]=createSignal(false);
  let active=true,posting=false;
  onCleanup(()=>{active=false;});
  async function perform(action:()=>Promise<void>) {
    if (posting) return;
    posting=true;save(true);fail("");
    try {await action();}
    catch (reason) {if (active) fail(requestError(reason));}
    finally {posting=false;if (active) save(false);}
  }
  function commit(archived:boolean) {
    if (props.locked || archived && props.pinned) return;
    void perform(async()=>{
      await props.api.saveSkill({...draft(),archived});
      if (active) props.done(true);
    });
  }
  return <fieldset disabled={saving()} class="details skill-editor" data-unsaved="true"
    onKeyDown={event=>{if (event.key==="Enter" && !event.isComposing && event.target.matches("input")) event.preventDefault();}}>
    <legend>{t("スキルの確認")}</legend>
    <small>{t("呼び出したときに手順をモデルに送信します。秘密や個人情報、意図しない指示がないことを確認してください。")}</small>
    <Show when={initial.revision>1 && props.history}>{load=>
      <label>{t("参照する版")}<select value={version()} onChange={event=>{
        const revision=Number(event.currentTarget.value);
        event.currentTarget.value=String(version());
        void perform(async()=>{
          const item=await load()({name:initial.name,revision});
          if (active) {edit({...item,revision:initial.revision});choose(revision);}
        });
      }}>{Array.from({length:initial.revision},(_,index)=>initial.revision-index).map(number=>
        <option value={number}>{t("第{0}版",number)}</option>)}</select></label>}
    </Show>
    <label>{t("スキル名")}<input disabled={!!props.history && !!initial.revision} placeholder="meeting-prep" value={draft().name} onInput={event=>edit(value=>({...value,name:event.currentTarget.value}))}/></label>
    <label>{t("スキルの説明")}<input readonly={props.locked} aria-label={t("スキルの説明")} value={draft().description} onInput={event=>edit(value=>({...value,description:event.currentTarget.value}))}/></label>
    <label>{t("手順")}<textarea readonly={props.locked} rows={7} value={draft().instructions} onInput={event=>edit(value=>({...value,instructions:event.currentTarget.value}))}/></label>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <div class="actions"><button type="button" disabled={props.locked} onClick={()=>commit(false)}>{t(version()===initial.revision ? "スキルを保存" : "新しい版として復元")}</button>
      <Show when={props.history && initial.revision>0}><button type="button" disabled={props.locked || props.pinned} onClick={()=>commit(true)}>{t("保管")}</button></Show>
      <button type="button" onClick={()=>props.done(false)}>{t("キャンセル")}</button></div>
  </fieldset>;
}
