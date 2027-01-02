import { createEffect, createSignal, onCleanup, Show, untrack } from "solid-js";
import { ChevronDown, CloudUpload, Copy, Send, Download, FileOutput, FileText, FolderOpen, Link2, Link2Off, MessageSquare, NotebookPen, Text } from "@lucide/solid";
import { Popover } from "../../../lib/components/ui/popover";
import type { Client } from "../../contract/api";
import type { DocumentPage, SummaryDriveState, SummaryFile } from "../../contract/library";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { richText } from "./rich-text";
import { DriveStatus, SummaryDelivery } from "./SummaryDelivery";
import "./output.css";

type Props={
  chat:(thread:string)=>void;configured:boolean;drive?:SummaryDriveState;
  api:Parameters<typeof SummaryDelivery>[0]["api"] & Pick<Client,"openViewLink"|"copySummary"|"summaryFile"|"saveSummaryFile"|"openSummaryFile"|"forgetSummaryFile">;
  changes:EventTarget;notify:(message:string)=>void;id:string;page:DocumentPage;revision:string;
  markdown:string;content:()=>HTMLDivElement;disabled:boolean;hasContent:boolean;trashed:boolean;
};

export function SummaryOutput(props:Props) {
  const t=createTranslator();
  const {api,id,changes,notify}=untrack(()=>({api:props.api,id:props.id,changes:props.changes,notify:props.notify}));
  const [file,show]=createSignal<SummaryFile|null>();
  const [error,fail]=createSignal("");
  const [delivery,review]=createSignal<"drive"|"chat">();
  const [busy,lock]=createSignal(false);
  const locked=()=>busy() || props.disabled;
  const canSave=()=>!props.trashed && props.hasContent;
  let working=false,active=true;
  onCleanup(()=>{active=false;});
  // A native save panel can outlive this tab. Publish to the same version if it has reopened.
  const target=()=>({id,current:props.page.current!,revision:props.revision || undefined});
  const eventName=()=>"summaryFile:"+id+":"+(props.revision || props.page.currentVersion);
  createEffect(()=>[eventName(),target()] as const,([event,input])=>{
    let pending=true;
    show(undefined);fail("");
    function receive(change:Event) {
      pending=false;show((change as CustomEvent<SummaryFile|null>).detail);
    }
    changes.addEventListener(event,receive);
    void api.summaryFile(input).then(result=>{if (pending) show(result);},reason=>{
      if (pending) {show(null);fail(requestError(reason));}
    });
    return ()=>{pending=false;changes.removeEventListener(event,receive);};
  });
  async function open(href:string) {
    fail("");
    try {await api.openViewLink({href});} catch (reason) {fail(requestError(reason));}
  }
  async function run(action:"markdown"|"docs"|"slack"|"save"|"linked"|"forget"|"finder"|"obsidian") {
    if (working || locked()) return;
    const input=target(),event=eventName(),destination=file();
    working=true;lock(true);fail("");
    try {
      if (action==="markdown" || action==="docs" || action==="slack") {
        if (!props.hasContent) return;
        const html=action==="markdown" ? undefined : richText(props.content(),action==="slack");
        await api.copySummary({markdown:props.markdown,html});
        notify(t("コピーしました"));
      } else if (action==="save" || action==="linked") {
        if (!canSave()) return;
        const result=await api.saveSummaryFile({...input,referenceImages:action==="linked"});
        if (!result) return;
        changes.dispatchEvent(new CustomEvent(event,{detail:result}));
        notify(t("書き出しました"));
      } else if (destination) {
        const request={...input,token:destination.token};
        if (action==="forget") {
          await api.forgetSummaryFile(request);
          changes.dispatchEvent(new CustomEvent(event,{detail:null}));
          notify(t("保存先を解除しました。ファイルは残っています。"));
        } else await api.openSummaryFile({...request,app:action});
      }
    } catch (reason) {
      if (active) fail(requestError(reason));
      else notify(requestError(reason));
    } finally {working=false;if (active) lock(false);}
  }
  return <div class="summary-output" aria-busy={busy() ? "true" : "false"} data-unsaved={busy() || undefined}>
    <Show when={error()}><span role="alert">{error()}</span></Show>
    <Popover menu align="end" label={t("コピー")} class="summary-menu" trigger={<><Copy/>{t("コピー")}<ChevronDown/></>}
      disabled={locked() || !props.hasContent}>
      {close=><>
        <button role="menuitem" onClick={()=>{close();void run("markdown");}}><Text/>{t("Markdown をコピー")}</button>
        <button role="menuitem" onClick={()=>{close();void run("docs");}}><FileText/>{t("Google Docs 用にコピー")}</button>
        <button role="menuitem" onClick={()=>{close();void run("slack");}}><MessageSquare/>{t("Slack 用にコピー")}</button>
      </>}
    </Popover>
    <Popover menu align="end" label={t("書き出し")} class="summary-menu" trigger={<><Download/>{t("書き出し")}<ChevronDown/></>}
      disabled={locked() || file()===undefined || !canSave() && !file()}>
      {close=><>
        <button role="menuitem" disabled={!canSave()} onClick={()=>{close();void run("save");}}><FileOutput/>
          <span>{t(file() ? "別のコピーを保存…" : "Markdown で保存…")}<small>{t("この版の要約と埋め込み画像を保存")}</small></span>
        </button>
        <Show when={canSave() && props.markdown.includes("![")}>
          <button role="menuitem" onClick={()=>{close();void run("linked");}}><Link2/>
            <span>{t("画像を参照する Markdown を保存…")}<small>{t("画像は保存せず、この Mac で Dahlia の起動中に表示")}</small></span>
          </button>
        </Show>
        <button role="menuitem" disabled={!canSave() || props.drive?.pending} onClick={()=>{close();review("drive");}}><CloudUpload/>
          <span>{t("Google Drive に保存…")}<small>{t("gcloud で画像付きの Google ドキュメントを作成")}</small></span>
        </button>
        <Show when={canSave() && !props.revision}>
          <button role="menuitem" onClick={()=>{close();review("chat");}}><Send/>
            <span>{t("Google ドキュメントに書き出す…")}<small>{t("要約と文字起こしをチャットで共有")}</small></span>
          </button>
        </Show>
        <Show when={file()}>{destination=><>
          <button role="menuitem" data-separate onClick={()=>{close();void run("finder");}}><FolderOpen/>
            <span>{t("Finder で表示")}<small>{destination().name}</small></span></button>
          <button role="menuitem" onClick={()=>{close();void run("obsidian");}}><NotebookPen/>{t("Obsidian で開く")}</button>
          <button role="menuitem" onClick={()=>{close();void run("forget");}}><Link2Off/><span>{t("保存先を解除")}
            <small>{t(destination().referenceImages ? "画像の参照を停止し、ファイルは残します" : "ファイルは削除しません")}</small></span></button>
        </>}</Show>
      </>}
    </Popover>
    <Show when={delivery()} keyed>{mode=><SummaryDelivery api={api} changes={changes} target={target()} viaChat={mode==="chat"}
      configured={props.configured} chat={props.chat} close={()=>review(undefined)}
      disabled={locked() || !canSave() || (mode==="drive" ? !!props.drive?.pending : !!props.revision)}/>}</Show>
    <Show when={props.drive}>{drive=><DriveStatus changes={changes} drive={drive()} disabled={locked()} open={open}/>}</Show>
    <Show when={file()}>{destination=><button class="summary-file" disabled={locked()} aria-label={t("{0} を Finder で表示",destination().name)}
      onClick={()=>run("finder")}><FolderOpen/><span>{destination().name}</span></button>}</Show>
  </div>;
}
