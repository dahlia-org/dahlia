import { createEffect, createSignal, For, Show } from "solid-js";
import { MeetingInfo } from "./MeetingInfo";
import { CalendarDays, Info, AudioLines, Camera, Download, FileText, LayoutDashboard, Maximize2, MessagesSquare, NotebookPen, Workflow } from "@lucide/solid";
import { Tabs } from "../../lib/components/ui/tabs";
import type { createMeetingEdits } from "./meeting-edits";
import type { Client } from "../contract/api";
import type { MeetingPage } from "../contract/library";
import type { MeetingSnapshot } from "../contract/workspace";
import { CanvasLink, CanvasViewer } from "./canvas/CanvasWindow";
import { ProjectMark } from "./projects/ProjectMark";
import { projectLabel, requestError } from "./language-core";
import { createTranslator } from "./language";
import { CheckAccess, RecordButton, type Controls } from "./Recording";
import { Summary } from "./summary/Summary";
import { Screenshots } from "./images/Screenshots";
import { Transcript } from "./Transcript";
import { Notes } from "./Notes";
import { LinkMeeting } from "./calendar/LinkMeeting";
import { LinkedEvent } from "./calendar/LinkedEvent";
import { occurrenceKey } from "./calendar/event-time";
import { date } from "./time";

type Calendar=Parameters<typeof LinkedEvent>[0];
type Picker=Parameters<typeof LinkMeeting>[0];
type InfoProps=Parameters<typeof MeetingInfo>[0];
type API=InfoProps["api"] & Picker["api"] & Calendar["api"] & Parameters<typeof Summary>[0]["api"] & Parameters<typeof Screenshots>[0]["api"] & Parameters<typeof Transcript>[0]["api"] & Pick<Client,"copy"|"saveExport"|"dismissMeetingError"|"document"|"openViewLink"|"showCanvas"|"copyCanvasLink"|"liveCanvas"|"interruptCanvas">;
type Props=Pick<Calendar,"plan"|"agenda"|"join"> & {
  source?:Picker["source"];saved:Picker["saved"];
  shooting:boolean;capture:()=>void;analyze:boolean;
  controls:Controls;start:()=>void;
  edits:ReturnType<typeof createMeetingEdits>;draft:boolean;
  projects:InfoProps["projects"];api:API;detail:MeetingSnapshot;meeting:MeetingPage;recording?:string;shot?:string;tab?:string;query?:string;
  generation:Parameters<typeof Summary>[0]["generation"];changes:EventTarget;notify:(message:string)=>void;visitShot:(shot:string)=>void;
  select:(tab:"summary"|"note"|"images"|"text"|"canvas"|"info")=>void;chat:(thread?:string)=>void;restore:()=>void;
};

export function MeetingPreview(props:Props) {
  const t=createTranslator();
  const project=()=>props.projects.find(item=>item.id===(props.detail.metadata ? props.detail.metadata.projectId : props.meeting.initialProject));
  const linked=()=>props.detail.metadata?.event ?? props.detail.draftEvent;
  const [input,display]=createSignal<string>();
  let field!:HTMLInputElement;
  // Writing the saved title during a detail refresh ends WebKit's marked text.
  createEffect(()=>input() ?? props.meeting.title,title=>{
    if (!field.dataset.composing && field.value!==title) field.value=title;
  });
  const remaining=()=>props.detail.canvasRecording===props.controls.job?.recording && props.controls.job?.phase==="recording"
    ? undefined : props.detail.canvasRecording;
  const [dismissError,failDismiss]=createSignal("");
  const {edits}=props;
  const shortcut=()=>props.controls.job?.phase!=="recording" || props.controls.job.meeting===props.meeting.id;
  function rename(title:string) {
    display(title);
    if (title!==props.meeting.title) edits.edit({...props.meeting,title},"title");
  }
  return <section class="panel details library meeting-preview tabs" data-unsaved={edits.dirty() || undefined}>
    <header class="meeting-header">
      <div class="title">
        <input class="meeting-title" aria-description={props.meeting.title} aria-label={t("ミーティング名")} placeholder={t("新しいミーティング")}
          maxlength={120} readonly={!!props.detail.metadata?.trashed}
          ref={element=>{field=element;if (props.draft && props.tab!=="note") queueMicrotask(()=>{if (field.isConnected && !document.querySelector("dialog[open]")) field.focus();});}}
          onCompositionStart={event=>{event.currentTarget.dataset.composing="true";}}
          onCompositionEnd={event=>{delete event.currentTarget.dataset.composing;rename(event.currentTarget.value);}}
          onInput={event=>{if (!event.currentTarget.dataset.composing && !event.isComposing) rename(event.currentTarget.value);}}
          onBlur={()=>{
            if (field.dataset.composing) {
              delete field.dataset.composing;
              field.value=props.meeting.title;
            }
            display(undefined);
          }}
          onKeyDown={event=>{if (event.key==="Enter" && !event.isComposing && event.keyCode!==229) event.currentTarget.blur();}}/>
        <div class="meta">
          <span><CalendarDays/><time>{date(props.meeting.created)}</time></span>
          <Show when={project()}>{item=>
            <button class="meeting-project" aria-description={projectLabel(item().name)} onClick={()=>props.select("info")}>
              <ProjectMark appearance={item().appearance}/><bdi class="truncate">{projectLabel(item().name)}</bdi>
            </button>}
          </Show>
        </div>
      </div>
      <div class="actions">
        <Show when={!props.detail.metadata?.trashed} fallback={<button onClick={props.restore}>{t("ゴミ箱から戻す")}</button>}>
          <Show when={!props.draft}><button onClick={()=>props.chat()}><MessagesSquare/>{t("チャット")}</button></Show>
          <Show when={!props.draft}><MeetingExport api={props.api} id={props.meeting.id} edits={edits} notify={props.notify}
            transcript={props.detail.recordings.some(item=>item.revisions.length>0)}/></Show>
          <Show when={!linked() && props.source}>{source=>
            <LinkMeeting api={props.api} changes={props.changes} id={props.meeting.id} source={source()} flush={edits.flush} saved={props.saved}/>}
          </Show>
          <RecordButton {...props.controls} id={props.meeting.id} start={props.start}/>
          <button id="capture" class="icon" aria-label={t("スクリーンショットを撮る")}
            aria-description={props.analyze ? t("撮影画像を AI に送信") : undefined}
            aria-keyshortcuts={shortcut() ? "Meta+Shift+S" : undefined} disabled={props.shooting} onClick={props.capture}>
            <Camera/>{props.analyze && <span>AI</span>}
          </button>
        </Show>
      </div>
    </header>
    <Show when={remaining() || props.detail.canvasRunning}>
      <div class="actions canvas-delivery">
        <Show when={remaining()}>{recording=>
          <button onClick={()=>void props.api.liveCanvas({recording:recording(),enabled:false}).catch(reason=>props.notify(requestError(reason)))}>
            {t("残りの送信を停止")}
          </button>}
        </Show>
        <Show when={props.detail.canvasRunning}>
          <button onClick={()=>void props.api.interruptCanvas({id:props.meeting.id}).catch(reason=>props.notify(requestError(reason)))}>
            {t("今回の Canvas 生成を中止")}
          </button>
        </Show>
      </div>
    </Show>
    <Show when={edits.error()}><p role="alert">{edits.error()} <button onClick={edits.flush}>{t("再試行")}</button></p></Show>
    <Show when={linked() && occurrenceKey(linked()!)} keyed>{_key=>
      <LinkedEvent api={props.api} id={props.meeting.id} linked={linked()!} agenda={props.agenda}
        trashed={!!props.detail.metadata?.trashed} blocked={!!props.controls.job} busy={props.controls.busy} plan={props.plan} join={props.join}/>}
    </Show>
    <For each={props.detail.errors}>{error=><p role="alert">{requestError(error.message)}
      {error.checkAccess && <CheckAccess changes={props.changes}/>}
      <button onClick={()=>{failDismiss("");void props.api.dismissMeetingError({id:props.meeting.id,errorId:error.id})
        .catch(reason=>failDismiss(requestError(reason)));}}>{t("閉じる")}</button>
    </p>}</For>
    <Show when={dismissError()}><p role="alert">{dismissError()}</p></Show>
    <Tabs label={t("会議の記録")} value={props.tab==="info" ? "info" : props.tab==="summary" ? "summary" : props.tab==="canvas" ? "canvas" : props.tab==="text" ? "text" : props.tab==="images" ? "images" : "note"} select={props.select} items={[
      {value:"summary",shortcut:"Meta+1",label:<><FileText/><span>{t("要約")}</span></>,content:()=>
        <Summary api={props.api} chat={props.chat} generation={props.generation} flush={edits.flush} changes={props.changes} notify={props.notify} id={props.meeting.id} detail={props.detail} draft={props.draft}
          visit={props.visitShot}/>},
      {value:"note",keepMounted:true,shortcut:"Meta+2",label:<><NotebookPen/><span>{t("メモ")}</span></>,content:()=><>
        <Notes page={props.meeting} autoFocus={props.draft && props.tab==="note"} readOnly={!!props.detail.metadata?.trashed} save={page=>edits.edit(page,"note")}/>
      </>},
      {value:"images",shortcut:"Meta+3",label:<><Camera/><span>{t("画像")}</span><Show when={props.detail.shots.length>0}><small>{props.detail.shots.length}</small></Show></>,
        content:()=><Screenshots api={props.api} id={props.meeting.id} shots={props.detail.shots} selected={props.shot}
          locked={props.controls.job?.meeting===props.meeting.id} readOnly={!!props.detail.metadata?.trashed} shortcut={shortcut() && !props.shooting}/>},
      {value:"text",shortcut:"Meta+4",label:<><AudioLines/><span>{t("文字起こし")}</span></>,content:()=>
        <Transcript api={props.api} initialRecording={props.recording} query={props.query} id={props.meeting.id} recordings={props.detail.recordings}
          canRecord={!props.controls.job && !props.controls.busy && !props.detail.metadata?.trashed} job={props.controls.job} readOnly={!!props.detail.metadata?.trashed}/>},
      {value:"canvas",get disabled(){return props.draft;},shortcut:"Meta+5",label:<><LayoutDashboard/><span>Canvas</span></>,content:()=>
        <MeetingCanvas api={props.api} id={props.meeting.id} current={props.detail.documents?.canvas} trashed={props.detail.metadata?.trashed}/>},
      {value:"info",shortcut:"Meta+6",label:<><Info/><span>{t("会議情報")}</span></>,content:()=>
        <MeetingInfo api={props.api} id={props.meeting.id} detail={props.detail} projects={props.projects} chat={props.chat}
          notify={props.notify} saved={props.saved} flush={edits.flush} recording={props.controls.job?.meeting===props.meeting.id}/>},
    ]}/>
  </section>;
}

function MeetingExport(props:Pick<Props,"api"|"edits"|"notify"> & {id:string;transcript:boolean}) {
  const t=createTranslator();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  let dialog!:HTMLDialogElement,field!:HTMLSelectElement,working=false;
  async function run(copy:boolean) {
    if (working) return;
    const format=field.value;
    if (format!=="markdown" && format!=="text" && format!=="srt") return;
    const input={id:props.id,format} as const;
    working=true;lock(true);fail("");
    try {
      if (!await props.edits.flush() || props.edits.pending()) {
        fail(props.edits.error() || t("保存を再試行"));return;
      }
      if (!dialog.isConnected) return;
      if (copy) await props.api.copy(input);
      else if (!await props.api.saveExport(input)) return;
      dialog.close();props.notify(t(copy ? "コピーしました" : "書き出しました"));
    } catch (reason) {fail(requestError(reason));}
    finally {working=false;lock(false);}
  }
  return <>
    <button class="icon" aria-label={t("会議を書き出す")} aria-haspopup="dialog" onClick={()=>{fail("");dialog.showModal();}}><Download/></button>
    <dialog ref={dialog} class="settings meeting-export" aria-label={t("会議を書き出す")} onCancel={event=>{if (working) event.preventDefault();}}>
      <h2>{t("会議を書き出す")}</h2>
      <label>{t("書き出し形式")}<select ref={field} disabled={busy()} onChange={()=>fail("")}>
        <option value="markdown">{t("会議全体（メモを含む Markdown）")}</option>
        <option value="text" disabled={!props.transcript}>{t("文字起こし（テキスト）")}</option>
        <option value="srt" disabled={!props.transcript}>{t("字幕（SRT）")}</option>
      </select></label>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <div class="actions">
        <button disabled={busy()} onClick={()=>dialog.close()}>{t("キャンセル")}</button>
        <button disabled={busy()} onClick={()=>run(true)}>{t("コピー")}</button>
        <button disabled={busy()} onClick={()=>run(false)}>{t("保存先を選択…")}</button>
      </div>
    </dialog>
  </>;
}

function MeetingCanvas(props:{api:API;id:string;current?:string|null;trashed?:boolean}) {
  const t=createTranslator();
  const [body,show]=createSignal<string|null>();
  const [error,fail]=createSignal("");
  const [openError,report]=createSignal("");
  const [retry,refresh]=createSignal(0);
  createEffect(()=>[props.id,props.current,retry()] as const,([id,current])=>{
    fail("");
    if (current===null) {show(null);return;}
    let active=true;
    void props.api.document({id,kind:"canvas"}).then(page=>{
      if (active) show(page.current ? page.body : null);
    },reason=>{if (active) {show(undefined);fail(requestError(reason));}});
    return ()=>{active=false;};
  });
  return <div class="editor" data-kind="canvas">
    <Show when={!props.trashed}><div class="canvas-actions">
      <Show when={openError()}><span role="alert">{openError()}</span></Show>
      <CanvasLink copy={()=>props.api.copyCanvasLink({id:props.id})}/>
      <button class="canvas-icon" aria-label={t("別ウィンドウで開く")}
        onClick={()=>{report("");void props.api.showCanvas({id:props.id}).catch(reason=>report(requestError(reason)));}}><Maximize2/></button>
    </div></Show>
    <Show when={error()}><p role="alert">{error()} <button onClick={()=>refresh(n=>n+1)}>{t("再試行")}</button></p></Show>
    <Show when={body()} fallback={body()===null ? <div class="empty canvas-waiting">
      <Workflow/><b>{t("まだキャンバスがありません")}</b>
    </div> : !error() && <p role="status">{t("読み込み中…")}</p>}>
      {source=><CanvasViewer api={props.api} source={source()}/>}
    </Show>
  </div>;
}
