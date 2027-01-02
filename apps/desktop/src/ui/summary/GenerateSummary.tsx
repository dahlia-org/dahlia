import { createEffect, createSignal, For, onCleanup, Show } from "solid-js";
import { CircleStop, Sparkles } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { Generation } from "../../contract/assistant";
import type { SummaryStyle } from "../../contract/ai-preferences";
import { SummaryStyleSelect } from "./SummaryStyleSelect";
import { sameModel } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import type { SummaryImageReview } from "../../contract/summary-images";
import type { MeetingSnapshot, WorkspaceOverview } from "../../contract/workspace";
import { ChatModel } from "../chat/ChatModel";
import { chatModelChoice, reasoningSteps } from "../chat/chat-model-options";
import { openAISettings } from "../setting-request";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { intensity } from "../reasoning";
import { SummaryImagePicker } from "./SummaryImagePicker";

type Props={api:Pick<Client,"generate"|"reviewSummaryImages"|"previewSummaryImage"|"interrupt"|"models">;id:string;
  changes:EventTarget;generation?:WorkspaceOverview["generation"];detail:MeetingSnapshot;current?:string|null;flush:()=>Promise<boolean>};

export function GenerateSummary(props:Props) {
  const t=createTranslator();
  const [composer,open]=createSignal(false);
  const [review,check]=createSignal<{images:SummaryImageReview;request:Generation}>();
  const [prompt,type]=createSignal("");
  const [style,choose]=createSignal<SummaryStyle|"">("");
  const [custom,select]=createSignal<ModelChoice>();
  const [catalog,models]=createSignal<ModelOption[]>();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const [stopping,stop]=createSignal(false);
  const model=()=>custom() ?? props.generation?.summaryModel;
  const levels=()=>reasoningSteps(catalog()?.find(item=>sameModel(item,model())));
  const disabled=()=>busy() || !!props.detail.generating || props.current===undefined || !!props.detail.metadata?.trashed;
  let dialog!:HTMLDialogElement,working=false,active=true;
  onCleanup(()=>{active=false;});
  createEffect(composer,visible=>{
    if (!visible) return;
    dialog.showModal();
    let reading=true;
    void props.api.models({}).then(items=>{if (reading) models(items);},reason=>{if (reading) fail(requestError(reason));});
    return ()=>{reading=false;dialog.close();};
  });
  function stale() {
    const pending=review();
    if (!pending) return "";
    if (pending.request.base!==props.current) return t("新しい版があります。");
    if (pending.images.candidates.some(candidate=>!props.detail.shots.some(shot=>
      shot.id===candidate.id && shot.version===candidate.version && !shot.hidden && !shot.caption?.trim())))
      return t("画像が変更されました。開き直してください。");
    return "";
  }
  async function generate(request:Generation) {
    if (working || disabled() || stale() || request.base!==props.current) return;
    working=true;lock(true);fail("");
    try {
      if (!await props.flush()) throw Error(t("保存を再試行"));
      if (!active) return;
      if (!request.imageSelection) {
        const images=await props.api.reviewSummaryImages({id:request.id,model:request.model});
        if (!active) return;
        if (images.candidates.length) {
          open(false);check({images,request});return;
        }
        request={...request,imageSelection:{revision:images.revision,included:[]}};
      }
      if (props.detail.generating || props.detail.metadata?.trashed || request.base!==props.current) throw Error(t("新しい版があります。"));
      open(false);check(undefined);
      await props.api.generate(request);
      if (active) {type("");select(undefined);}
    } catch (reason) {
      if (active) {check(undefined);fail(requestError(reason));}
    }
    finally {working=false;if (active) lock(false);}
  }
  async function interrupt(runId:string) {
    if (stopping()) return;
    stop(true);fail("");
    try {await props.api.interrupt({id:props.id,runId});}
    catch (reason) {fail(requestError(reason));}
    finally {stop(false);}
  }
  const title=()=>props.current ? t("要約を再生成") : t("{0}を作成",t("要約"));
  return <div class="actions summary-generation" data-unsaved={busy() || !!prompt() || undefined}>
    <button disabled={disabled()} onClick={()=>{fail("");open(true);}} aria-haspopup="dialog"><Sparkles/>
      {t(props.detail.generating==="summary" || busy() ? "生成中…" : props.current ? "再生成" : "AI で生成")}</button>
    <Show when={props.detail.generating==="summary" && props.detail.generationRunId} keyed>{runId=>
      <button disabled={stopping()} onClick={()=>interrupt(runId)}><CircleStop/>{t("AI 生成を中止")}</button>}
    </Show>
    <Show when={error() && !composer() && !review()}><p role="alert">{error()}</p></Show>
    <Show when={composer()}>
      <dialog ref={dialog} class="settings summary-composer" aria-label={title()} onCancel={event=>{event.preventDefault();if (!working) open(false);}}>
        <h2>{title()}</h2>
        <p>{t("会議の内容を設定したモデルに送って要約を生成します。")}</p>
        <ChatModel label={t("要約モデル")} catalog={catalog()} current={model()} custom={!!custom()} disabled={disabled()}
          choose={item=>select(item ? chatModelChoice(item,model()) : undefined)}/>
        <Show when={levels().length>0}><label>{t("推論強度")}<select value={model()?.thinking ?? ""} disabled={disabled()} onChange={event=>{
          const choice=model();
          if (choice) select({...choice,thinking:levels().find(level=>level===event.currentTarget.value)});
        }}>
          <For each={levels()}>{level=><option value={level ?? ""}>{level ? t(intensity[level]) : t("デフォルト")}</option>}</For>
        </select></label></Show>
        <label>{t("要約スタイル")}<SummaryStyleSelect value={style()} disabled={disabled()} choose={choose} defaultStyle={props.generation?.summaryStyle}/></label>
        <label>{t("追加の指示（任意）")}<textarea readonly={busy()} value={prompt()} onInput={event=>type(event.currentTarget.value)}/></label>
        <Show when={error()}><p role="alert">{error()}</p></Show>
        <div class="actions">
          <button disabled={busy()} onClick={()=>open(false)}>{t("キャンセル")}</button>
          <button disabled={disabled()} onClick={()=>{
            if (!model()) return openAISettings(props.changes,dialog,()=>open(false));
            void generate({id:props.id,operation:"summary",base:props.current,
              detail:style() || props.generation?.summaryStyle,prompt:prompt(),model:custom()});
          }}>{model() ? t("AI で生成") : t("AI を設定")}</button>
        </div>
      </dialog>
    </Show>
    <Show when={review()} keyed>{pending=><SummaryImagePicker api={props.api} id={props.id} review={pending.images} model={pending.request.model}
      stale={stale()} disabled={disabled()} cancel={()=>{if (!working) {check(undefined);open(true);}}}
      confirm={imageSelection=>generate({...pending.request,imageSelection})}/>}</Show>
  </div>;
}
