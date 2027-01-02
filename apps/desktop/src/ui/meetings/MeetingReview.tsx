import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import { ArrowRight, FolderInput, Sparkles, Star, Trash2 } from "@lucide/solid";
import type { SummaryStyle } from "../../contract/ai-preferences";
import type { WorkspaceOverview } from "../../contract/workspace";
import { SummaryStyleSelect } from "../summary/SummaryStyleSelect";
import type { Client } from "../../contract/api";
import { unassigned, type Project } from "../../contract/library";
import type { SelectedMeeting } from "../../contract/meeting-selection";
import { clickedBackdrop } from "../dialog-backdrop";
import { projectLabel, requestError } from "../language-core";
import { createTranslator } from "../language";
import { openAISettings } from "../setting-request";
import { date } from "../time";
import { previewChanges, reviewSelection, type Review as SelectionReview } from "./review";
import "./selection.css";

export type Review=SelectionReview & {opener?:HTMLElement;done?:()=>void};
type Props={
  api:Pick<Client,"reviewMeetings"|"organizeMeetings"|"summarizeMany">;
  changes:EventTarget;generation?:WorkspaceOverview["generation"];batch:boolean;
  projects:Project[];recording?:string;review:Review;
  close:()=>void;done:(message:string)=>void;
};
const modes=[["projects","プロジェクト",FolderInput],["favorites","お気に入り",Star],["summary","要約",Sparkles],["trash","ゴミ箱",Trash2]] as const;

export function MeetingReview(props:Props) {
  const t=createTranslator();
  const {ids,mode:initial}=untrack(()=>props.review);
  const restoring=initial==="restore";
  const [mode,choose]=createSignal(initial);
  const [expected,display]=createSignal<SelectedMeeting[]>();
  const [destination,move]=createSignal("");
  const [favorite,star]=createSignal(true);
  const [style,setStyle]=createSignal<SummaryStyle|"">("");
  const summary=()=>mode()==="summary";
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  let dialog!:HTMLDialogElement;
  let saving=false;
  createEffect(()=>true,()=>{
    dialog.showModal();
    let live=true;
    void reviewSelection(props.api,ids,restoring).then(rows=>{
      if (!live) return;
      display(rows);
      star(!rows.every(row=>row.favorite));
    },reason=>{if (live) fail(requestError(reason));});
    return ()=>{live=false;dialog.close();};
  });
  const names=createMemo(()=>new Map(props.projects.map(project=>[project.id,project.name])));
  const membership=(id:string|null)=>projectLabel(id===null ? null : names().get(id) ?? "");
  const preview=createMemo(()=>previewChanges(expected(),mode(),props.projects,destination(),favorite()));
  const count=()=>preview().edits.size;
  const blocked=()=>mode()==="trash" && ids.includes(props.recording ?? "");
  const setup=()=>summary() && !props.batch && !props.generation?.summaryConfigured;
  const disabled=()=>busy() || blocked() || !expected() || !!error() ||
    (summary() ? props.batch : !count());
  function close() {if (!saving) props.close();}
  async function apply() {
    const rows=expected(),{action,edits}=preview();
    if (saving || disabled() || !rows) return;
    if (setup()) return openAISettings(props.changes,dialog,close,props.review.opener);
    saving=true;lock(true);
    try {
      if (summary() && props.generation) {
        await props.api.summarizeMany({ids,detail:style() || undefined,summaryImages:props.generation.summaryImages});
        props.done(t("{0}件の要約を開始しました",ids.length));
      } else if (action) {
        await props.api.organizeMeetings({expected:rows,action});
        props.done(t("{0}件の会議を更新しました",edits.size));
      }
    } catch (reason) {fail(requestError(reason));}
    finally {saving=false;lock(false);}
  }
  return <dialog class="settings meeting-review" aria-labelledby="meeting-review-title" ref={dialog}
    onCancel={event=>{event.preventDefault();close();}} onClick={event=>{if (clickedBackdrop(event)) close();}}>
    <h2 id="meeting-review-title">{t(restoring ? "ゴミ箱から戻す" : "会議の操作")}<span>{t("{0} 件を選択中",ids.length)}</span></h2>
    <Show when={!restoring}><div role="group" class="review-modes" aria-label={t("会議の操作")}>
      {modes.map(([key,label,Icon])=><button aria-pressed={mode()===key ? "true" : "false"} disabled={busy()}
        onClick={()=>choose(key)}><Icon/>{t(label)}</button>)}
    </div></Show>
    <Show when={mode()==="projects"}><div class="review-fields">
      <select disabled={busy()} aria-label={t("プロジェクト")} value={destination()} onChange={event=>move(event.currentTarget.value)}>
        <option value="">{t("移動先を選択…")}</option>
        <option value={unassigned}>{t("未分類")}</option>
        <For each={props.projects} keyed={row=>row.id}>{row=><option value={row().id}>{projectLabel(row().name)}</option>}</For>
      </select>
    </div></Show>
    <Show when={mode()==="favorites"}><div class="review-fields">
      <select disabled={busy()} aria-label={t("お気に入り")} value={favorite() ? "add" : "remove"} onChange={event=>star(event.currentTarget.value==="add")}>
        <option value="add">{t("お気に入りに追加")}</option><option value="remove">{t("お気に入りから外す")}</option>
      </select>
    </div></Show>
    <Show when={summary()}>
      <Show when={!props.batch} fallback={<p>{t("前の一括要約の結果を確認してください。")}</p>}>
        <Show when={props.generation?.summaryConfigured} fallback={<p>{t("設定で要約モデルを選択してください。")}</p>}>
          <div class="review-fields"><SummaryStyleSelect value={style()} choose={setStyle} disabled={busy()} defaultStyle={props.generation?.summaryStyle}/></div>
          <p>{t("{0}件の保存済みの会議内容（メモ・発話・参加者・画像の説明）を設定したモデルに送信し、要約を新しい版として保存しますか？",ids.length)}</p>
          <Show when={props.generation?.summaryImages}><p class="review-images">{t("各会議で説明のない表示中の画像も、最大8枚ずつ画像認識モデルに送ります。")}</p></Show>
        </Show>
      </Show>
    </Show>
    <Show when={mode()==="trash"}><p>{t("ゴミ箱から会議を戻せます。待機中の画像解析やタスクは取り消され、復元しても再開しません。")}</p></Show>
    <Show when={expected()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>
      <ul class="review-rows" aria-label={t("選択した会議")} tabindex={0}>
        <For each={expected()}>{row=>{
          const edit=()=>preview().edits.get(row.id);
          return <li>
            <div>
              <Show when={row.favorite}><Star aria-label={t("お気に入り")}/></Show>
              <bdi class="truncate">{row.title}</bdi><time>{date(row.created)}</time>
            </div>
            <Show when={mode()==="projects"}><div class="review-membership">
              <bdi>{membership(row.projectId)}</bdi>
              <Show when={edit()?.projectId!==undefined}><ArrowRight aria-label={t("変更後")}/><bdi>{membership(edit()!.projectId!)}</bdi></Show>
            </div></Show>
            <Show when={preview().action && !edit()}><small>{t("変更なし")}</small></Show>
          </li>;
        }}</For>
      </ul>
    </Show>
    <Show when={blocked()}><p role="alert">{t("録音または文字起こしが完了してから操作してください。")}</p></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <div class="review-buttons">
      <button autofocus disabled={busy()} onClick={close}>{t("キャンセル")}</button>
      <button class={mode()==="trash" ? "destructive" : "commit"} disabled={disabled()} onClick={apply}>
        {busy() ? t("処理中…") : setup() ? t("AI を設定") : summary() ? t("{0}件を要約",ids.length) : t(restoring ? "{0}件を戻す" : mode()==="trash" ? "{0}件をゴミ箱に移動" : "{0}件を変更",count())}
      </button>
    </div>
  </dialog>;
}
