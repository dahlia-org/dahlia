import { sharesWorkerData, type ToolReview, type WorkerReview, type ProjectReview } from "../../contract/tool-review";
import type { CalendarReview, CalendarEditReview } from "../../contract/calendar-review";
import type { ThreadReview } from "../../contract/thread-review";
import type { DelegationReview } from "../../contract/delegations";
import type { FileReview } from "../../contract/chat-files";
import type { InboxReview } from "../../contract/inbox-items";
import { translate } from "../language-core";
import { operationName } from "./operation-labels";

const fileTitles = {list: "ファイルの一覧を共有", read: "文書の内容を共有", create: "文書を新規作成", replace: "文書の上書きを確認"} as const;
function fileReviewTitle(request: FileReview) {
  return translate(fileTitles[request.action]);
}

function projectReviewTitle(review:ProjectReview) {
  if (review.action==="assign") return translate("会議の所属を変更");
  return review.action==="create" ? translate("プロジェクトを作成") : translate("プロジェクトを変更");
}

const threadActions={list:"会話の一覧を共有",search:"会話の検索結果を共有",read:"他の会話の発言を共有",rename:"会話名を変更",create:"個人チャットを作成",
  launch:"新しい会話で開始",send:"他の会話に依頼",wait:"依頼の結果を共有",interrupt:"依頼を中止"} as const;
function threadReviewTitle(review:ThreadReview) {
  return translate(threadActions[review.action]);
}

const calendarTitles={list:"予定の一覧を共有",get:"予定の詳細を共有",busy:"予定が入っている時間だけを共有"} as const;
function calendarReviewTitle(review:CalendarReview) {
  return translate(calendarTitles[review.action]);
}

const editTitles={create:"新しい予定を確認",update:"予定の変更を確認",delete:"予定の削除を確認",respond:"出欠の返信を確認"} as const;
const editReplies={accepted:"承諾して返信",declined:"辞退して返信",tentative:"仮承諾して返信"} as const;
const editActions={create:"予定を作成",update:"変更を適用",delete:"この予定を削除"} as const;
function calendarEditTitle(review:CalendarEditReview) {
  return translate(editTitles[review.action]);
}
function calendarEditAction(review:CalendarEditReview) {
  return translate(review.action==="respond" ? editReplies[review.response] : editActions[review.action]);
}

const delegationTitles={launch:"ヘルパーに依頼",status:"ヘルパーの進捗を共有",cancel:"ヘルパーを中止"} as const;
function delegationTitle(review:DelegationReview) {
  return translate(review.action==="status" && review.item.excerpt ? "ヘルパーの結果を共有" : delegationTitles[review.action]);
}

function inboxTitle(review:InboxReview) {
  if (review.action==="create") return translate("受信箱に追加");
  return translate(review.action==="read" ? "受信箱の内容をモデルに共有" : "イベントを閉じる");
}

const workerTitles = {list:"タスク一覧をモデルに共有",search:"タスクの検索結果をモデルに共有",read:"タスクの内容をモデルに共有",receipt:"受付済みの依頼を確認",
  launch:"タスクを依頼",send:"追加で依頼",interrupt:"タスクを中止",rename:"会話名を変更",wait:"タスクの結果を待つ"} as const;
function workerTitle(review:WorkerReview) {
  if (review.action==="interrupt" && !review.prompt) return translate("送信を取り消す");
  if (review.action==="interrupt" && review.queued.length) return translate("送信待ちも含めて中止");
  if (review.action==="send" && review.delivery==="steer") return translate("実行中のタスクに今伝える");
  if (review.action==="send" && review.delivery==="queue") return translate("次の依頼として追加");
  if (review.action==="list" && review.helpers) return translate("ヘルパーを含むタスク一覧を共有");
  if (review.action==="finish") return translate(review.resolution==="done" ? "タスクを完了にする" : "タスクを見送りにする");
  return review.action === "send" && review.item.notice === "question" ? translate("質問に回答") : translate(workerTitles[review.action]);
}

const scheduleActions = {create:"オートメーションを作成",update:"オートメーションを編集",pause:"オートメーションを一時停止",resume:"オートメーションを再開",delete:"オートメーションを削除"} as const;
export type Confirmation=Exclude<ToolReview,{kind:"workerWait"}>;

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
    case "schedules": return translate("オートメーションをモデルに共有");
    case "schedule": return translate(scheduleActions[request.action]);
    case "soul": return translate("Bot の役割を変更");
    case "checklist": return request.action === "read" ? translate("継続リストをモデルに共有") : translate("継続リストを更新");
  }
}

export function presentation(request:Confirmation):{label:string;Icon:"CalendarClock"|"FilePenLine"|"ListChecks"|"Settings2"|"ShieldCheck";destructive:boolean;accept:string} {
  const label=title(request);
  if (request.kind==="mcpPage") return {label,Icon:"ShieldCheck",destructive:false,
    accept:translate(request.action==="open" ? "ブラウザで開く" : "完了して再送")};
  if (request.kind === "web") return {label,Icon:"ShieldCheck",destructive:false,accept:translate("今回のみ許可")};
  if (request.kind === "file") {
    const sharing = request.action === "list" || request.action === "read";
    return {label, Icon: sharing ? "ShieldCheck" : "FilePenLine", destructive: request.action === "replace",
      accept: sharing ? translate("今回だけ共有") : request.action === "create" ? translate("文書を作成") : translate("上書き保存")};
  }
  if (request.kind==="threads") {
    if (request.action==="interrupt") return {label,Icon:"ListChecks",destructive:true,accept:label};
    if (request.action==="launch") return {label,Icon:"ListChecks",destructive:false,accept:label};
    if (request.action==="send") return {label,Icon:"ListChecks",destructive:false,accept:translate(request.steer ? "今伝える" : "依頼を送信")};
    if (request.action==="wait" && (request.run.status==="queued" || request.run.status==="running")) {
      return {label,Icon:"ShieldCheck",destructive:false,accept:translate("結果を待つ")};
    }
    const edit=request.action==="create" || request.action==="rename";
    return {label,Icon:edit ? "FilePenLine" : "ShieldCheck",destructive:false,accept:edit ? label : translate("今回だけ共有")};
  }
  if (request.kind==="workers" && request.action==="send" && request.delivery) return {
    label,Icon:"ListChecks",destructive:false,accept:translate(request.delivery==="steer" ? "今伝える" : "送信待ちに追加"),
  };
  if (request.kind==="inbox") return {label,Icon:request.action==="read" ? "ShieldCheck" : "ListChecks",
    destructive:request.action==="close",accept:request.action==="read" ? translate("今回だけ共有") : label};
  if (request.kind==="delegation") return {label,Icon:"ListChecks",destructive:request.action==="cancel",
    accept:request.action==="status" ? translate("今回だけ共有") : label};
  const sharing = request.kind === "calendar" || request.kind === "schedules" || request.kind === "checklist" && request.action === "read" ||
    request.kind === "workers" && sharesWorkerData(request);
  const destructive = (request.kind === "schedule" || request.kind === "calendarEdit") && request.action === "delete" || request.kind === "workers" && request.action === "interrupt" ||
    request.kind === "reminders" && request.action === "cancel";
  const calendar = request.kind === "schedule" || request.kind === "reminders" || request.kind === "calendarEdit";
  const Icon = request.kind === "settings" ? "Settings2" : request.kind === "external" || sharing ? "ShieldCheck" : calendar ? "CalendarClock" : request.kind === "workers" ? "ListChecks" : "FilePenLine";
  const waiting=request.kind==="workers" && request.action==="wait" && (request.item.status==="pending" || request.item.status==="running");
  const accept = request.kind === "external" ? translate("今回のみ許可") : waiting ? translate("結果を待つ") : sharing ? translate("今回だけ共有")
    : request.kind === "calendarEdit" ? calendarEditAction(request) : calendar || request.kind === "workers" ? label : translate("変更を保存");
  return {label,Icon,destructive,accept};
}
