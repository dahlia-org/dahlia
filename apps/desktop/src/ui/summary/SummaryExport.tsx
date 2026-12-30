import { useEffect, useState } from "react";
import { Check, CloudUpload, Download, ExternalLink, FileOutput, FolderOpen, Link2, Link2Off, NotebookPen, Send } from "lucide-react";
import type { Client } from "../../contract/api";
import { EditorDialog } from "../EditorDialog";
import type { SummaryDriveState, DrivePreview, SummaryDriveResult, SummaryFile, SummaryTarget } from "../../contract/library";
import { requestError, translate } from "../language";
import { SummaryMenu, type SummaryAction } from "./SummaryMenu";

type Props = {
  changes:EventTarget; version:string; saveFailed:(reason:unknown)=>void;
  drive?:SummaryDriveState; openSettings:()=>void;
  api:Client; target:SummaryTarget; hasImages:boolean; canSave:boolean; disabled:boolean; share?:()=>void;
};

function verificationWarning({verified,transcriptVerified}:SummaryDriveResult) {
  if (transcriptVerified===false) return translate(verified
    ? "要約を保存しましたが、文字起こし全文を確認できませんでした。Google ドキュメントを開いて確認してください。"
    : "文書を作成しましたが、画像と文字起こし全文を確認できませんでした。Google ドキュメントを開いて確認してください。");
  if (!verified) return translate("保存しましたが、画像の取り込みを確認できませんでした。Google ドキュメントを開いて確認してください。");
}

export function SummaryExport({changes,version,saveFailed,drive,openSettings,api,target,hasImages,canSave,disabled,share}:Props) {
  const document=drive?.href;
  const {id,current,revision}=target;
  const [file,setFile]=useState<SummaryFile|null>();
  const [preview,setPreview]=useState<DrivePreview>();
  const [includeTranscript,setIncludeTranscript]=useState(true);
  const [driveError,setDriveError]=useState<{runId?:string;message:string}>();
  const [busy,setBusy]=useState(false);
  const [error,report]=useState("");
  const [message,notify]=useState("");
  useEffect(()=>{
    if (!message) return;
    const timer=setTimeout(()=>notify(""),3500);
    return ()=>clearTimeout(timer);
  },[message]);
  const destinationEvent=`summaryFile:${id}:${version}`;
  useEffect(()=>{
    // A save can finish after switching away from this revision and back.
    let active=true;
    function updated(event:Event) {
      active=false;
      setFile((event as CustomEvent<SummaryFile|null>).detail);
    }
    changes.addEventListener(destinationEvent,updated);
    api.summaryFile({id,current,revision}).then(result=>{if (active) setFile(result);}).catch(reason=>{
      if (active) {setFile(null);report(requestError(reason));}
    });
    return ()=>{active=false;changes.removeEventListener(destinationEvent,updated);};
  },[api,id,current,revision,changes,destinationEvent]);

  function publish(file:SummaryFile|null,message:string) {
    changes.dispatchEvent(new CustomEvent(destinationEvent,{detail:file}));
    notify(message);
  }

  async function perform(action:"linked"|"drive"|"open"|"save"|"forget"|"finder"|"obsidian",href=document) {
    if (busy || disabled) return;
    setBusy(true); report(""); notify("");
    try {
      if (action==="drive") {
        setIncludeTranscript(true);
        setDriveError(undefined);
        setPreview(await api.previewSummaryDrive(target));
      } else if (action==="open") { if (href) await api.openViewLink({href}); }
      else if (action==="save" || action==="linked") {
        const saved=await api.saveSummaryFile({...target,referenceImages:action==="linked"});
        if (saved) publish(saved,translate("書き出しました"));
      } else if (file) {
        const request={...target,token:file.token};
        if (action==="forget") {
          await api.forgetSummaryFile(request);
          publish(null,translate("保存先を解除しました。ファイルは残っています。"));
        } else await api.openSummaryFile({...request,app:action});
      }
    } catch (reason) {
      if (action==="drive") setDriveError({runId:drive?.runId,message:requestError(reason)});
      else if (action==="save" || action==="linked") saveFailed(reason);
      else report(requestError(reason));
    }
    finally { setBusy(false); }
  }

  async function upload() {
    if (!preview || disabled || !canSave || drive?.pending) return;
    await api.uploadSummaryDrive({...target,runId:preview.runId,email:preview.email,digest:preview.digest,
      transcriptDigest:includeTranscript ? preview.transcriptDigest : undefined});
    setPreview(undefined);
  }

  const actions:SummaryAction[]=[{
    label:translate(file ? "別のコピーを保存…" : "Markdown で保存…"), icon:FileOutput, disabled:!canSave,
    detail:translate("この版の要約と埋め込み画像を保存"), run:()=>perform("save"),
  },{
    label:translate("Google Drive に保存…"),icon:CloudUpload,disabled:!canSave || drive?.pending,
    detail:translate("gcloud で画像付きの Google ドキュメントを作成"),run:()=>perform("drive"),
  }];
  if (canSave && hasImages) actions.splice(1,0,{
    label:translate("画像を参照する Markdown を保存…"),icon:Link2,
    detail:translate("画像は保存せず、この Mac で Dahlia の起動中に表示"),run:()=>perform("linked"),
  });
  if (canSave && share) actions.push({label:translate("Google ドキュメントに書き出す…"), icon:Send,
    detail:translate("要約と文字起こしをチャットで共有"),run:share});
  if (file) actions.push(
    {label:translate("Finder で表示"),icon:FolderOpen,detail:file.name,separate:true,run:()=>perform("finder")},
    {label:translate("Obsidian で開く"),icon:NotebookPen,run:()=>perform("obsidian")},
    {label:translate("保存先を解除"),icon:Link2Off,detail:translate(file.referenceImages ? "画像の参照を停止し、ファイルは残します" : "ファイルは削除しません"),run:()=>perform("forget")},
  );
  const problem=(driveError?.runId===drive?.runId && driveError?.message) || (drive?.error && requestError(drive.error));
  const warning=drive?.result && verificationWarning(drive.result);
  const locked=disabled || busy || file===undefined;
  return <>
    {error && <span role="alert">{error}</span>}
    {message && <span role="status"><Check aria-hidden/>{message}</span>}
    {drive?.pending && <span role="status">{translate("Google Drive に保存中…")}</span>}
    {problem && <span role="alert">{problem} <button type="button" onClick={openSettings}>{translate("要約の設定")}</button></span>}
    {warning && <span role="alert">{warning}</span>}
    {!!drive?.earlierIssues.length && <details className="summary-save-issues">
      <summary>{translate("過去の保存で確認が必要なもの（{0} 件）",drive.earlierIssues.length)}</summary>
      {drive.earlierIssues.map(({runId,error,result})=><p key={runId}>
        {error && requestError(error)}
        {result && <>{verificationWarning(result)} <button type="button" disabled={locked}
          onClick={()=>perform("open",result.href)}>{translate("Google ドキュメントを開く")}</button></>}
      </p>)}
    </details>}
    <SummaryMenu icon={Download} label={translate("書き出し")} actions={actions} disabled={locked || !canSave && !file}/>
    {preview && <EditorDialog title={translate("Google Drive に保存")} submit={translate("保存")} dirty={false}
      close={()=>setPreview(undefined)} save={upload} disabled={disabled || !canSave || !!drive?.pending}>
      <p>{translate("「{0}」を {1} のマイドライブに新しい Google ドキュメントとして保存します。",preview.title,preview.email)}</p>
      <p>{translate("この版の要約と埋め込み画像 {0} 枚を送信します。メモは含みません。",preview.images)}</p>
      {preview.mermaidBlocks>0 && <small>{translate("Mermaid ブロック {0} 件は図に変換し、描画できないものはコードのまま保存します。",preview.mermaidBlocks)}</small>}
      {preview.transcriptDigest ? <label>
        <input type="checkbox" checked={includeTranscript} onChange={event=>setIncludeTranscript(event.target.checked)}/>
        {translate("この会議の最新の確定文字起こし全文を別タブに追加")}
      </label> : <small>{translate("確定した文字起こしがないため、要約のみ保存します。")}</small>}
      <small>{translate("この Mac の gcloud の認証情報を使います。共有設定は変更しません。")}</small>
    </EditorDialog>}
    {document && <button type="button" className="summary-file" disabled={locked} onClick={()=>perform("open")}>
      <ExternalLink aria-hidden/><span>{translate(drive?.error || drive?.pending ? "前回の Google ドキュメントを開く" : "Google ドキュメントを開く")}</span>
    </button>}
    {file && <button type="button" className="summary-file" disabled={locked} onClick={()=>perform("finder")}
      aria-description={translate("Finder で表示")} aria-label={translate("{0} を Finder で表示",file.name)}>
      <FolderOpen aria-hidden/><span>{file.name}</span>
    </button>}
  </>;
}
