import { createEffect, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { ExternalLink } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { ReferencePreview } from "../../contract/assistant";
import { googleDriveService } from "../../contract/gateway";
import type { DrivePreview, SummaryDriveResult, SummaryDriveState, SummaryTarget } from "../../contract/library";
import { createServiceAccess, ServicePicker } from "../chat/ServicePicker";
import { requestError } from "../language-core";
import { requestSetting } from "../setting-request";
import { createTranslator } from "../language";

const driveSettings={page:"generation",focus:"summary.autoDrive"} as const;

type Props={
  api:Pick<Client,"previewSummaryDrive"|"uploadSummaryDrive"|"previewReference"|"shareSummary"|"gateways">;
  changes:EventTarget;target:SummaryTarget;viaChat:boolean;configured:boolean;disabled:boolean;
  close:()=>void;chat:(thread:string)=>void;
};

export function SummaryDelivery(props:Props) {
  const t=createTranslator();
  const {api,changes,target,viaChat}=untrack(()=>({api:props.api,changes:props.changes,target:props.target,viaChat:props.viaChat}));
  const [drive,preview]=createSignal<DrivePreview>();
  const [original,display]=createSignal<ReferencePreview>();
  const [include,includeTranscript]=createSignal(true);
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const access=createServiceAccess(api,changes,()=>viaChat,googleDriveService);
  const title=()=>t(viaChat ? "Google ドキュメントに書き出す" : "Google Drive に保存");
  let dialog!:HTMLDialogElement,working=false,active=true;
  onCleanup(()=>{active=false;dialog.close();});
  createEffect(()=>true,()=>{
    dialog.showModal();
    const load=viaChat ? api.previewReference({id:target.id,kind:"transcript"}).then(display) : api.previewSummaryDrive(target).then(preview);
    void load.catch(reason=>{if (active) fail(requestError(reason));});
  });
  const disabled=()=>props.disabled || busy() || (viaChat ? !props.configured || !original() || !access.selection().value : !drive());
  function configure() {
    dialog.close();
    props.close();
    void requestSetting(changes,viaChat ? {page:"providers"} : driveSettings);
  }
  async function send() {
    if (working || disabled()) return;
    working=true;lock(true);fail("");
    try {
      const source=original(),external=access.selection().value,item=drive();
      if (viaChat && source && external) {
        const thread=await api.shareSummary({id:target.id,summary:target.current,transcript:source.digest,external});
        if (active) {dialog.close();props.close();props.chat(thread);}
      } else if (item) {
        const {runId,email,digest,transcriptDigest}=item;
        await api.uploadSummaryDrive({...target,runId,email,digest,transcriptDigest:include() ? transcriptDigest : undefined});
        if (active) props.close();
      }
    } catch (reason) {if (active) fail(requestError(reason));}
    finally {working=false;if (active) lock(false);}
  }
  return <dialog class="settings summary-delivery" ref={dialog} aria-label={title()} onCancel={event=>{event.preventDefault();if (!working) props.close();}}>
    <h2>{title()}</h2>
    <Show when={!error() && !drive() && !original()}><p role="status">{t("読み込み中…")}</p></Show>
    <Show when={drive()}>{item=><>
      <p>{t("「{0}」を {1} のマイドライブに新しい Google ドキュメントとして保存します。",item().title,item().email)}</p>
      <p>{t("この版の要約と埋め込み画像 {0} 枚を送信します。メモは含みません。",item().images)}</p>
      <Show when={item().mermaidBlocks>0}><small>{t("Mermaid ブロック {0} 件は図に変換し、描画できないものはコードのまま保存します。",item().mermaidBlocks)}</small></Show>
      <Show when={item().transcriptDigest} fallback={<small>{t("確定した文字起こしがないため、要約のみ保存します。")}</small>}>
        <label><input type="checkbox" checked={include()} disabled={busy()} onChange={event=>includeTranscript(event.currentTarget.checked)}/>
          {t("この会議の最新の確定文字起こし全文を別タブに追加")}</label>
      </Show>
      <small>{t("この Mac の gcloud の認証情報を使います。共有設定は変更しません。")}</small>
    </>}</Show>
    <Show when={original()}>{source=><>
      <p>{t("「{0}」の会議名・日時・保存済み要約・確定文字起こし全文をチャットモデルに送ります。Google Drive の MCP を選び、外部への送信内容はチャットで毎回確認してください。",source().title)}</p>
      <details><summary>{t("文字起こしを確認")}</summary><pre class="reference-preview">{source().body}</pre></details>
      <Show when={props.configured} fallback={<p>{t("設定でチャットモデルを選択してください。")}</p>}>
        <ServicePicker access={access} disabled={busy()}/>
      </Show>
    </>}</Show>
    <Show when={error()}><p role="alert">{error()} <Show when={!viaChat}>
      <button disabled={busy()} onClick={configure}>{t("要約の設定")}</button>
    </Show></p></Show>
    <div class="actions">
      <button autofocus disabled={busy()} onClick={()=>{if (!working) props.close();}}>{t("キャンセル")}</button>
      <Show when={viaChat && !props.configured} fallback={
        <button disabled={disabled()} onClick={send}>{t(viaChat ? "新しいチャットで依頼" : "保存")}</button>
      }><button onClick={configure}>{t("チャットモデルを設定")}</button></Show>
    </div>
  </dialog>;
}

export function DriveStatus(props:{changes:EventTarget;drive:SummaryDriveState;disabled:boolean;open:(href:string)=>void}) {
  const t=createTranslator();
  function warning({verified,transcriptVerified}:SummaryDriveResult) {
    if (transcriptVerified===false) return t(verified
      ? "要約を保存しましたが、文字起こし全文を確認できませんでした。Google ドキュメントを開いて確認してください。"
      : "文書を作成しましたが、画像と文字起こし全文を確認できませんでした。Google ドキュメントを開いて確認してください。");
    if (!verified) return t("保存しましたが、画像の取り込みを確認できませんでした。Google ドキュメントを開いて確認してください。");
  }
  return <>
    <Show when={props.drive.pending}><span role="status">{t("Google Drive に保存中…")}</span></Show>
    <Show when={props.drive.error}>{message=><span role="alert">{requestError(message())}
      <button disabled={props.disabled} onClick={()=>void requestSetting(props.changes,driveSettings)}>{t("要約の設定")}</button>
    </span>}</Show>
    <Show when={props.drive.result && warning(props.drive.result)}>{message=><span role="alert">{message()}</span>}</Show>
    <Show when={props.drive.earlierIssues.length>0}><details class="summary-save-issues">
      <summary>{t("過去の保存で確認が必要なもの（{0} 件）",props.drive.earlierIssues.length)}</summary>
      <For each={props.drive.earlierIssues}>{issue=><p>
        {issue.error && requestError(issue.error)}
        <Show when={issue.result}>{result=><>{warning(result())}
          <button disabled={props.disabled} onClick={()=>props.open(result().href)}>{t("Google ドキュメントを開く")}</button>
        </>}</Show>
      </p>}</For>
    </details></Show>
    <Show when={props.drive.href}>{url=><button class="summary-file" disabled={props.disabled} onClick={()=>props.open(url())}>
      <ExternalLink/><span>{t(props.drive.error || props.drive.pending ? "前回の Google ドキュメントを開く" : "Google ドキュメントを開く")}</span>
    </button>}</Show>
  </>;
}
