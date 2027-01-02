import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { Info, X } from "@lucide/solid";
import { ChatModel } from "./chat/ChatModel";
import type { AutoReviewConfig } from "../contract/gateway";
import { readReviewConfig, reviewChanged, type ReviewAPI } from "./auto-review-config";
import { requestError } from "./language-core";
import { createTranslator } from "./language";
import "./auto-review.css";
import "./editor-dialog.css";

export function AutoReviewDialog(props:{api:ReviewAPI;close:()=>void}) {
  const t=createTranslator();
  let dialog!:HTMLDialogElement,committing=false;
  const [snapshot,display]=createSignal<Awaited<ReturnType<typeof readReviewConfig>>>();
  const [draft,edit]=createSignal<AutoReviewConfig>();
  const [revision,retry]=createSignal(0);
  const [discard,confirm]=createSignal(false);
  const [saving,lock]=createSignal(false);
  const [failure,fail]=createSignal("");
  const dirty=()=>reviewChanged(snapshot()?.config,draft());
  const models=()=>snapshot()?.models ?? [];
  const accounts=()=>snapshot()?.accounts ?? [];
  const current=createMemo(()=>models().find(item=>item.provider===draft()?.reviewProvider && item.model===draft()?.reviewModel));
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  createEffect(revision,()=>{
    let active=true;
    display(undefined);edit(undefined);fail("");
    void readReviewConfig(props.api).then(result=>{
      if (active) {display(result);edit(result.config);}
    });
    return ()=>{active=false;};
  });
  function cancel() {
    if (committing) return;
    if (dirty()) confirm(value=>!value);
    else props.close();
  }
  async function save() {
    const previous=snapshot()?.config,value=draft();
    if (!previous || !value || !dirty() || committing || discard()) return;
    committing=true;lock(true);fail("");
    try {await props.api.saveAutoReview({previous,value});props.close();}
    catch (reason) {committing=false;lock(false);fail(requestError(reason));}
  }
  return <dialog ref={dialog} class="editor-dialog" aria-label={t("AI 審査の設定")} aria-busy={saving() ? "true" : "false"}
    onClick={event=>{if (event.target===dialog) cancel();}} onCancel={event=>{event.preventDefault();cancel();}}>
    <form class="details" data-unsaved={dirty() || saving() || undefined} onSubmit={event=>{event.preventDefault();void save();}}>
      <div class="editor-dialog-title"><h2>{t("AI 審査の設定")}</h2>
        <button type="button" class="quiet" aria-label={t("閉じる")} disabled={saving()} onClick={cancel}><X/></button>
      </div>
      <fieldset class="editor-fields" disabled={saving() || discard()}>
        <Show when={!snapshot()}><p role="status">{t("読み込み中…")}</p></Show>
        <Show when={snapshot()?.error}>{message=><div role="alert">{message()} <button type="button" disabled={dirty()} onClick={()=>retry(n=>n+1)}>{t("再試行")}</button></div>}</Show>
        <Show when={draft()}>{value=>
          <div class="auto-review-config">
            <small>{t("すべてのチャットに共通の設定です。この会話の承認方法は変わりません。")}</small>
            <div data-setting="agents.autoReviewModel">
              <span>{t("AI 審査モデル")}</span>
              <div class="model-field">
                <ChatModel review label={t("AI 審査モデル")} catalog={models()} custom={!!value().reviewModel}
                  current={value().reviewModel ? {provider:value().reviewProvider,model:value().reviewModel} : undefined}
                  disabled={saving() || discard() || !value().reviewModel && !models().length}
                  choose={item=>edit({...value(),reviewModel:item?.model ?? "",reviewProvider:item?.provider ?? ""})}/>
              </div>
              <Show when={current()?.hidden}><small>{t("候補では非表示・選択は維持されます")}</small></Show>
              <small>{t(value().reviewModel ? "通常の AI 審査では、履歴と操作内容をこのモデルに追加送信します。利用できない場合は手動で確認します。"
                : "モデルを選ぶまで、AI 審査の会話でも操作を毎回手動で確認します。")}</small>
            </div>
            <div data-setting="agents.autoReviewTriage" class="review-triage">
              <label>{t("OpenJev 事前審査")}
                <select disabled={!value().triageHost && !accounts().length} aria-describedby="triage-scope"
                  onChange={event=>edit({...value(),triageHost:event.currentTarget.value})}>
                  <option value="" selected={!value().triageHost}>{t("オフ")}</option>
                  <Show when={value().triageHost && !accounts().some(item=>item.host===value().triageHost)}>
                    <option value={value().triageHost} disabled selected>{value().triageHost} · {t("利用不可")}</option>
                  </Show>
                  <For each={accounts()}>{item=><option value={item.host} selected={item.host===value().triageHost}>{item.host}</option>}</For>
                </select>
              </label>
              <small id="triage-scope">{t(!value().triageHost && !accounts().length ? "「AI アカウント」で Databricks に接続すると選択できます。" :
                "AI 審査モデルの選択が必要です。メッセージと予定操作を選んだ接続先に送り、日常的な操作では通常の審査を省略します。")}</small>
              <details><summary><Info size={14} aria-hidden="true"/>{t("送信内容と判定方法")}</summary>
                <small>{t("OpenJev に送るのは、入力したメッセージ、作業フォルダの場所、予定操作です。確信度 0.85 未満や判定失敗時は通常の AI 審査に戻ります。操作を拒否した後は、その実行が終わるまで事前審査を使いません。")}</small>
              </details>
            </div>
          </div>}
        </Show>
      </fieldset>
      <Show when={failure()}><p role="alert">{failure()}</p></Show>
      <Show when={discard()} fallback={<div class="editor-dialog-actions">
        <button type="button" onClick={cancel} disabled={saving()}>{t("キャンセル")}</button>
        <button class="primary" disabled={saving() || !dirty()}>{t("保存")}</button>
      </div>}>
        <div class="editor-dialog-actions" role="alert">{t("変更を破棄しますか？")}
          <button type="button" onClick={()=>confirm(false)}>{t("編集を続ける")}</button>
          <button type="button" onClick={props.close}>{t("破棄")}</button>
        </div>
      </Show>
    </form>
  </dialog>;
}
