import { ArrowRight, ArrowUpRight, ListChecks, Route, Search } from "lucide-react";
import type { HelperSummary } from "../../contract/delegations";
import type { WorkerReview } from "../../contract/tool-review";
import { workerActive, type WorkerSummary } from "../../contract/tasks";
import { language, translate } from "../language";
import { helperLabel, taskLabel } from "./task-label";
import { useDestinationLabel } from "../model-catalog";
import { SignalDetails } from "./SignalDetails";

const titles = {list:"タスク一覧をモデルに共有",search:"タスクの検索結果をモデルに共有",read:"タスクの内容をモデルに共有",receipt:"受付済みの依頼を確認",
  launch:"タスクを依頼",send:"追加で依頼",interrupt:"タスクを中止",rename:"会話名を変更",wait:"タスクの結果を待つ"} as const;

export function workerTitle(review:WorkerReview) {
  if (review.action==="interrupt" && !review.prompt) return translate("送信を取り消す");
  if (review.action==="interrupt" && review.queued.length) return translate("送信待ちも含めて中止");
  if (review.action==="send" && review.delivery==="steer") return translate("実行中のタスクに今伝える");
  if (review.action==="send" && review.delivery==="queue") return translate("次の依頼として追加");
  if (review.action==="list" && review.helpers) return translate("ヘルパーを含むタスク一覧を共有");
  if (review.action==="finish") return translate(review.resolution==="done" ? "タスクを完了にする" : "タスクを見送りにする");
  return review.action === "send" && review.item.notice === "question" ? translate("質問に回答") : translate(titles[review.action]);
}

export function WorkerLine({item}:{item:WorkerSummary|HelperSummary}) {
  const helper="kind" in item;
  return <span className="worker-line" data-notice={!helper && item.status === "completed" ? item.notice : undefined}>
    <span className="task-badge" data-status={item.status}>{helper ? helperLabel(item.status) : taskLabel(item)}</span>
    {helper && <span className="worker-outcome">{translate("ヘルパー")}</span>}
    {!helper && item.resolution && <span className="worker-outcome">{translate(item.resolution==="done" ? "完了" : "見送り済み")}</span>}
    <bdi>{item.title}</bdi>
    <time>{new Date(item.created).toLocaleString(language(),{month:"short",day:"numeric",hour:"2-digit",minute:"2-digit"})}</time>
  </span>;
}

export function WorkerDetails({review}:{review:WorkerReview}) {
  const modelLabel=useDestinationLabel();
  if (review.action==="receipt") return <>
    <pre dir="auto">{review.message}</pre>
    <small>{translate("この依頼は受付済みです。識別用 ID だけを返し、再送しません。")}</small>
  </>;
  if (review.action==="search") return <>
    <div className="worker-query"><Search aria-hidden="true"/><bdi>{review.query}</bdi>
      <span>{translate("{0} 件を共有",review.items.length)}</span></div>
    {review.items.length ? review.items.map(item=><WorkerLine key={item.id} item={item}/>) : <p>{translate("該当するタスクはありません。")}</p>}
    <small>{translate("一覧にあるタスクの名前・日時・状態と識別用 ID を共有します。本文は含みません。")}</small>
    {review.more && <small>{translate("続きは別の確認で共有します。")}</small>}
  </>;
  if (review.action==="rename") return <>
    <div className="worker-rename">
      <div><small>{translate("変更前")}</small><bdi>{review.before}</bdi></div>
      <ArrowRight aria-hidden="true"/>
      <div><small>{translate("新しい会話名")}</small><bdi>{review.after}</bdi></div>
    </div>
    <small>{translate("依頼内容や返信は変わりません。")}</small>
  </>;
  if (review.action === "list") return <>
    {review.items.length ? review.items.map(item=><WorkerLine key={item.id} item={item}/>) : <p>{translate("まだタスクはありません。")}</p>}
    {review.helpers && <small>{translate("ヘルパーはこの会話からの依頼だけです。結果の受け取りにはなりません。")}</small>}
    <small>{translate("一覧にあるタスクの名前・日時・状態と識別用 ID を共有します。本文は含みません。")}</small>
    {review.more && <small>{translate("続きは別の確認で共有します。")}</small>}
  </>;
  return <>
    {review.action !== "launch" && <WorkerLine item={review.item}/>}
    {review.action === "wait" && <p className="review-disclosure">{workerActive(review.item)
      ? translate("最長 {0} 秒待ち、実行状況と識別用 ID だけを共有します。返信の本文は別に確認します。",Math.ceil(review.timeout/1000))
      : translate("この実行は終了しています。実行状況と識別用 ID だけを共有します。")}</p>}
    {(review.action === "read" || review.action === "interrupt") && review.prompt && <><small>{translate("依頼内容")}</small><pre>{review.prompt}</pre></>}
    {review.action === "read" && <>
      {review.result && <><small>{translate("最新の返信")}</small><pre>{review.result}</pre></>}
      {review.more && <small>{translate("続きは別の確認で共有します。")}</small>}
    </>}
    {review.action === "interrupt" && <>
      {review.queued.length>0 && <>
        <strong>{translate("取り消す送信待ち · {0} 件",review.queued.length)}</strong>
        {review.queued.map(entry=><pre key={entry.runId} dir="auto">{entry.preview}</pre>)}
      </>}
      <small>{review.prompt ? translate("このタスクだけを中止します。オートメーションや過去の結果は残ります。")
        : translate("ここに表示した依頼だけを取り消します。今の作業は止まりません。")}</small>
    </>}
    {review.action === "finish" && <p className="review-disclosure">{workerActive(review.item)
      ? translate("実行は中止せず、終了後に会話を対応済みに移します。未読や質問・提案はそのままです。")
      : translate("会話を対応済みに移します。未読や質問・提案はそのままです。受信箱から元に戻せます。")}</p>}
    {(review.action === "launch" || review.action === "send") && <>
      <div className="worker-destination">
        <Route aria-hidden="true"/>
        <span>{translate(review.action==="send" && review.delivery==="steer" ? "実行中のモデル" : review.action==="launch" && review.suggested ? "提案モデル" : "手動タスクのモデル")}</span>
        <bdi>{modelLabel(review.destination.model ? review.destination : null)}</bdi>
      </div>
      <pre dir="auto">{review.message}</pre>
      {review.events && <>
        <strong>{translate("今回だけ添付するイベント（{0} 件）",review.events.length)}</strong>
        <SignalDetails events={review.events}/>
        <small>{translate("受付時に添付したイベントを対応済みにします。再試行や追加依頼には引き継ぎません。")}</small>
      </>}
      {review.action==="send" && review.delivery ? <p className="review-disclosure">{review.delivery==="steer"
        ? translate("今の作業にこの指示を加えます。間に合わなかった場合は、次の依頼として自動送信しません。")
        : translate("今の作業が終わったら、この依頼とタスクの直近40件を送ります。送信前なら受信箱で取り消せます。")}</p>
        : <small>{review.action === "launch" ? translate("この依頼を別のタスクとして実行します。会話履歴・会議検索・メモリーは渡しません。")
          : translate("続けると、このタスクの直近40件と返信を手動タスクのモデルに送ります。外部操作は行いません。")}</small>}
    </>}
  </>;
}

type Props = {workers:WorkerSummary[]; open:(id:string)=>void; inbox:()=>void; busy:boolean};

export function WorkerActivity({workers,open,inbox,busy}:Props) {
  if (!workers.length) return null;
  return <section className="worker-activity" aria-label={translate("この会話からの依頼")}>
    <div><ListChecks/>{translate("この会話からの依頼")}
      <button className="quiet" disabled={busy} onClick={inbox}>{translate("受信箱")}<ArrowUpRight/></button>
    </div>
    {workers.map(item=><button key={item.id} className="quiet" disabled={busy} onClick={()=>item.thread ? open(item.thread) : inbox()}>
      <WorkerLine item={item}/><ArrowUpRight/>
    </button>)}
  </section>;
}
