import { useContext, useLayoutEffect, useRef, useState } from "react";
import { CalendarClock, FilePenLine, ListChecks, Maximize2, Minimize2, Settings2, ShieldCheck } from "lucide-react";
import { sharesWorkerData, type ReviewFallback, type ToolReview } from "../contract/tool-review";
import type { ScheduleDraft } from "../contract/tasks";
import type { ModelChoice } from "../contract/provider";
import { ModelCatalog, useDestinationLabel } from "./model-catalog";
import { resolveDestination } from "./reasoning";
import { routeLabel, scheduleRecipient, type BotThreads } from "./agents/automation-route";
import { scheduleLabel, sharingScope, usesClock } from "./agents/schedule-options";
import { translate } from "./language";
import { ProjectDetails, projectReviewTitle } from "./chat/ProjectReview";
import { WorkerDetails, workerTitle } from "./agents/WorkerActivity";
import { WorkerWait } from "./agents/WorkerWait";
import { DelegationDetails, delegationTitle } from "./chat/DelegationReview";
import { ThreadDetails, threadReviewTitle } from "./chat/ThreadReview";
import { FileDetails, fileReviewTitle } from "./chat/FileReview";
import { ReminderDetails } from "./agents/Reminders";
import { InboxDetails, inboxTitle } from "./agents/InboxReview";
import { SettingsReview, unitySetting } from "./chat/SettingsReview";
import { CalendarDetails, CalendarRoute, calendarReviewTitle } from "./chat/CalendarReview";
import { CalendarEditDetails, calendarEditAction, calendarEditTitle } from "./chat/CalendarEditReview";
import { ExternalToolReview } from "./chat/ExternalToolReview";
import { operationName } from "./chat/operation-labels";
import "./chat/tool-review.css";

const scheduleActions = {create:"予定を追加",update:"予定を編集",pause:"予定を一時停止",resume:"予定を再開",delete:"予定を削除"} as const;
const fallbackNotice = {
  tooLarge:"AI の審査上限を超えています。操作の全文を確認してください。",
  unavailable:"AI 審査を利用できません。今回の操作を確認してください。",
  unconfigured:"AI 審査モデルが未選択のため、操作ごとに確認します。",
} as const satisfies Record<ReviewFallback,string>;

type Confirmation=Exclude<ToolReview,{kind:"workerWait"}>;

function title(request:Confirmation) {
  switch (request.kind) {
    case "web": return operationName(`mcp__dahlia_web_access__${request.operation}`);
    case "project": return projectReviewTitle(request);
    case "file": return fileReviewTitle(request);
    case "calendar": return calendarReviewTitle(request);
    case "calendarEdit": return calendarEditTitle(request);
    case "settings": return translate("設定の変更を確認");
    case "workers": return workerTitle(request);
    case "inbox": return inboxTitle(request);
    case "delegation": return delegationTitle(request);
    case "threads": return threadReviewTitle(request);
    case "reminders": return request.action==="create" ? translate("リマインダーを追加") : translate("リマインダーを取り消す");
    case "external": return translate("この内容を送信して実行しますか？");
    case "mcpPage": return translate(request.action==="open" ? "ブラウザでこのページを開きますか？" : "ブラウザでの操作は完了しましたか？");
    case "schedules": return translate("予定をモデルに共有");
    case "schedule": return translate(scheduleActions[request.action]);
    case "soul": return translate("Bot の役割を変更");
    case "checklist": return request.action === "read" ? translate("継続リストをモデルに共有") : translate("継続リストを更新");
  }
}

function ScheduleSummary({item,threads,automatic}:{item:ScheduleDraft;threads?:BotThreads;automatic?:ModelChoice}) {
  const label=useDestinationLabel();
  const destination=item.destination ?? automatic;
  return <div className="review-schedule"><bdi>{scheduleLabel(item)}</bdi>
    {item.route && <small>{routeLabel(item.route,threads)}</small>}
    {destination && <small>{translate("送信先：{0}",destination.model ? label(destination) : translate("未選択"))}</small>}
    <pre>{item.prompt}</pre></div>;
}

function Details({request,threads}:{request:Confirmation;threads?:BotThreads}) {
  switch (request.kind) {
    case "web": return <div className="external-review">
      <p>{translate(request.operation === "get_search_content" ? "この会話で取得した結果を AI に共有します。" :
        request.operation === "fetch_content" ? "指定した URL を外部から読み取り、内容を AI に共有します。" :
        "検索サービスに次の内容を送り、結果を AI に共有します。")}</p>
      <pre dir="ltr">{request.arguments}</pre>
    </div>;
    case "project": return <ProjectDetails review={request}/>;
    case "file": return <FileDetails request={request}/>;
    case "calendar": return <CalendarDetails review={request}/>;
    case "calendarEdit": return <CalendarEditDetails review={request}/>;
    case "settings": return <SettingsReview {...request}/>;
    case "workers": return <WorkerDetails review={request}/>;
    case "inbox": return <InboxDetails review={request}/>;
    case "delegation": return <DelegationDetails review={request}/>;
    case "threads": return <ThreadDetails review={request}/>;
    case "reminders": return <ReminderDetails review={request} paused={request.paused}/>;
    case "mcpPage":
    case "external": return <ExternalToolReview request={request}/>;
    case "schedules": return request.schedules.length ? request.schedules.map(item=><div key={item.id}>
      {!item.enabled && <small>{translate("停止中")}</small>}<ScheduleSummary threads={threads} item={item}/></div>) : translate("予定はありません");
    case "schedule": {
      const {action,previous,draft} = request;
      const replaces = previous && (previous.trigger !== draft.trigger || previous.minutes !== draft.minutes || previous.prompt !== draft.prompt || JSON.stringify(previous.route)!==JSON.stringify(draft.route));
      return <>
        {action === "update" && previous && <details><summary>{translate("変更前")}</summary><ScheduleSummary threads={threads} item={previous}/></details>}
        <ScheduleSummary threads={threads} item={draft} automatic={request.automatic}/>
        {usesClock(draft.trigger) && <small>{translate("Mac の現地時刻（{0}）に合わせます。移動しても同じ日には繰り返しません。", Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
        {action === "delete" || action === "update" && replaces ? <small>{translate("変更を保存すると、この予定で待機中のタスクは中止されます。")}</small> : null}
        {action === "pause" ? <small>{translate("一時停止すると、待機中のタスクも再開まで保留されます。")}</small> : action !== "delete" && <>
          {draft.route ? <>
            <small>{scheduleRecipient(!!(draft.destination ?? request.automatic)?.model)}</small>
            <small>{translate("この予定は Bot の役割、スキルとメモリーの先頭200行を送信します。")}</small>
            {draft.route.runsIn!=="new" && <small>{translate("実行先の会話履歴もモデルに送信します。")}</small>}
          </> : <small>{translate("アプリ起動中、録音・文字起こしが終わってから実行します。指示と役割を設定中のモデルに送ります。メモリーは送りません。")}</small>}
          {sharingScope(draft.trigger) && <p className="review-disclosure">{sharingScope(draft.trigger)}</p>}
          {action === "update" && !previous?.enabled && <small>{translate("この予定は一時停止のままです。")}</small>}
        </>}
        {request.paused && <small>{translate("自動実行は停止中です。Bot の設定から有効にできます。")}</small>}
      </>;
    }
    case "soul":
    case "checklist": {
      if (request.action === "read") return <pre>{request.body || translate("項目はありません")}</pre>;
      return <>
        {request.before && <><small>{translate("変更前")}</small><pre>{request.before}</pre></>}
        <small>{translate("保存する内容")}</small><pre>{request.after}</pre>
        {request.kind === "soul" && <p className="review-disclosure">{translate("次の会話と自動実行から、この役割を使います。")}</p>}
      </>;
    }
  }
}

function presentation(request:Confirmation) {
  const label=title(request);
  if (request.kind==="mcpPage") return {label,Icon:ShieldCheck,destructive:false,
    accept:translate(request.action==="open" ? "ブラウザで開く" : "完了して再送")};
  if (request.kind === "web") return {label,Icon:ShieldCheck,destructive:false,accept:translate("今回のみ許可")};
  if (request.kind === "file") {
    const sharing = request.action === "list" || request.action === "read";
    return {label, Icon: sharing ? ShieldCheck : FilePenLine, destructive: request.action === "replace",
      accept: sharing ? translate("今回だけ共有") : request.action === "create" ? translate("文書を作成") : translate("上書き保存")};
  }
  if (request.kind==="threads") {
    if (request.action==="interrupt") return {label,Icon:ListChecks,destructive:true,accept:label};
    if (request.action==="launch") return {label,Icon:ListChecks,destructive:false,accept:label};
    if (request.action==="send") return {label,Icon:ListChecks,destructive:false,accept:translate(request.steer ? "今伝える" : "依頼を送信")};
    if (request.action==="wait" && (request.run.status==="queued" || request.run.status==="running")) {
      return {label,Icon:ShieldCheck,destructive:false,accept:translate("結果を待つ")};
    }
    const edit=request.action==="create" || request.action==="rename";
    return {label,Icon:edit ? FilePenLine : ShieldCheck,destructive:false,accept:edit ? label : translate("今回だけ共有")};
  }
  if (request.kind==="workers" && request.action==="send" && request.delivery) return {
    label,Icon:ListChecks,destructive:false,accept:translate(request.delivery==="steer" ? "今伝える" : "送信待ちに追加"),
  };
  if (request.kind==="inbox") return {label,Icon:request.action==="read" ? ShieldCheck : ListChecks,
    destructive:request.action==="close",accept:request.action==="read" ? translate("今回だけ共有") : label};
  if (request.kind==="delegation") return {label,Icon:ListChecks,destructive:request.action==="cancel",
    accept:request.action==="status" ? translate("今回だけ共有") : label};
  const sharing = request.kind === "calendar" || request.kind === "schedules" || request.kind === "checklist" && request.action === "read" ||
    request.kind === "workers" && sharesWorkerData(request);
  const destructive = (request.kind === "schedule" || request.kind === "calendarEdit") && request.action === "delete" || request.kind === "workers" && request.action === "interrupt" ||
    request.kind === "reminders" && request.action === "cancel";
  const calendar = request.kind === "schedule" || request.kind === "reminders" || request.kind === "calendarEdit";
  const Icon = request.kind === "settings" ? Settings2 : request.kind === "external" || sharing ? ShieldCheck : calendar ? CalendarClock : request.kind === "workers" ? ListChecks : FilePenLine;
  const waiting=request.kind==="workers" && request.action==="wait" && (request.item.status==="pending" || request.item.status==="running");
  const accept = request.kind === "external" ? translate("今回のみ許可") : waiting ? translate("結果を待つ") : sharing ? translate("今回だけ共有")
    : request.kind === "calendarEdit" ? calendarEditAction(request) : calendar || request.kind === "workers" ? label : translate("変更を保存");
  return {label,Icon,destructive,accept};
}

export function ToolConfirmation({request,threads,noticeModel,decide,stop}:{request:ToolReview;threads?:BotThreads;noticeModel?:ModelChoice;decide:(allow:boolean)=>Promise<boolean>;stop?:()=>Promise<void>}) {
  const modelLabel=useDestinationLabel();
  const catalog=useContext(ModelCatalog)?.catalog;
  const destinations:ModelChoice[]=[];
  if (noticeModel) destinations.push(noticeModel);
  if (request.kind==="schedule" && request.action!=="delete" && request.action!=="pause") {
    const choice=request.draft.destination ?? request.automatic;
    if (choice) destinations.push(choice);
  }
  if (request.kind==="settings") for (const {id,after} of request.changes) {
    const choice=unitySetting(id,after);
    if (choice) destinations.push(choice);
  }
  if (request.kind==="workers" && "destination" in request) destinations.push(request.destination);
  if (request.kind==="delegation" && request.action==="launch") destinations.push(request.destination,request.recipient);
  if (request.kind==="threads" && "model" in request) {
    destinations.push(request.model);
    if (request.action==="send" && request.recipient) destinations.push(request.recipient);
  }
  const unresolved=destinations.some(choice=>!resolveDestination(choice,catalog));
  const [busy,setBusy] = useState(false);
  const modal=useRef<HTMLDialogElement>(null);
  const content=useRef<HTMLDivElement>(null);
  const resize=useRef<HTMLButtonElement>(null);
  const position=useRef<{top:number; open:boolean[]}|undefined>(undefined);
  const [expanded,setExpanded]=useState(false);
  function toggleSize() {
    const body=content.current!;
    position.current={top:body.scrollTop,open:Array.from(body.querySelectorAll("details"),element=>element.open)};
    setExpanded(!expanded);
  }
  useLayoutEffect(()=>{
    const body=content.current;
    const saved=position.current;
    if (!body || !saved) return;
    const dialog=modal.current;
    dialog?.showModal();
    body.querySelectorAll("details").forEach((element,index)=>element.open=!!saved.open[index]);
    body.scrollTop=saved.top;
    resize.current?.focus({preventScroll:true});
    return ()=>dialog?.close();
  },[expanded]);
  const cancelRun=stop && <button type="button" disabled={busy} onClick={()=>{
    setBusy(true);
    void stop().finally(()=>setBusy(false));
  }}>{translate("生成を中止する")}</button>;
  if (request.kind==="workerWait") return <WorkerWait {...request} busy={busy} stop={()=>choose(false)}>{cancelRun}</WorkerWait>;
  const {label,Icon,destructive,accept}=presentation(request);
  async function choose(allow:boolean) {
    if (busy) return;
    setBusy(true);
    if (!await decide(allow)) setBusy(false);
  }
  const name=request.kind==="external" ? translate("外部ツールの実行確認") : label;
  const panel=<section className="tool-review" aria-label={name}>
    <div className="review-heading" role="status"><Icon aria-hidden="true"/><strong>{label}</strong>{"agent" in request && <bdi>{request.agent}</bdi>}
      <button type="button" ref={resize} className="quiet review-size" aria-label={expanded ? translate("元の大きさに戻す") : translate("確認内容を広げる")}
        onClick={toggleSize}>{expanded ? <Minimize2/> : <Maximize2/>}</button>
    </div>
    {request.kind==="calendar" && <CalendarRoute {...request}/>}
    {noticeModel && <small className="review-notice">{translate("イベント通知 · {0} · 操作ごとに確認",modelLabel(noticeModel))}</small>}
    <div className="review-content" ref={content} tabIndex={0}>
      {request.fallback && <p className="review-fallback">{translate(fallbackNotice[request.fallback])}</p>}
      <Details request={request} threads={threads}/>
    </div>
    <div className="actions">
      {!!request.remainingReviews && <small role="status">{translate("ほかに確認待ち {0} 件",request.remainingReviews)}</small>}
      {cancelRun}
      <button disabled={busy} onClick={()=>choose(false)}>{translate(request.kind==="mcpPage" ? "キャンセル" : "拒否")}</button>
      <button className={destructive ? "danger" : "primary"} disabled={busy || unresolved} onClick={()=>choose(true)}>{accept}</button></div>
  </section>;
  if (!expanded) return panel;
  return <dialog ref={modal} aria-label={name} className="review-expanded"
    onCancel={event=>{event.preventDefault();toggleSize();}}>{panel}</dialog>;
}
