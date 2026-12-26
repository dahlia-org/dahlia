import { ArrowDown, ArrowRight, Bot, MessageCircle, MessagesSquare, Mic } from "lucide-react";
import type { ThreadMessage, ThreadReview, ThreadReviewRoute, ThreadSummary } from "../../contract/thread-review";
import { threadExcerpt, threadRunActive } from "../../contract/thread-runs";
import { helperLabel } from "../agents/task-label";
import { language, translate } from "../language";
import { useDestinationLabel } from "../model-catalog";
import { isOwnMessage, threadOriginLabel } from "./thread-origin";
import "./thread-review.css";

const actions={list:"会話の一覧を共有",search:"会話の検索結果を共有",read:"他の会話の発言を共有",rename:"会話名を変更",create:"個人チャットを作成",
  launch:"新しい会話で開始",send:"他の会話に依頼",wait:"依頼の結果を共有",interrupt:"依頼を中止"} as const;
const states={idle:"実行なし",queued:"待機中",running:"実行中",waitingForUser:"確認待ち",failed:"失敗",interrupted:"実行中断"} as const;
const icons={meeting:Mic,personal:MessageCircle,agent:Bot,helper:MessagesSquare};

export function threadReviewTitle(review:ThreadReview) {
  return translate(actions[review.action]);
}

function Summary({item,format}:{item:ThreadSummary;format:Intl.DateTimeFormat}) {
  const Icon=icons[item.source];
  const label=item.owner ?? translate(item.source==="helper" ? "ヘルパー" : item.source==="meeting" ? "新しいミーティング" : "個人チャット");
  return <div className="thread-review-summary">
    <Icon aria-hidden/>
    <div><strong><bdi>{item.title || translate("新しい会話")}</bdi></strong>
      <small><bdi>{label}</bdi> · {format.format(item.updated)} · {translate(states[item.status])}</small></div>
  </div>;
}

function speaker(message:ThreadMessage) {
  if (message.threadOrigin) return threadOriginLabel(message.threadOrigin);
  if (message.agentTurn) return translate(message.agentTurn==="notice" ? "イベント通知" : "最初のメッセージ");
  return "AI";
}

function ThreadRoute({route}:{route:ThreadReviewRoute}) {
  const modelLabel=useDestinationLabel();
  const {parent,destination,model,recipient}=route;
  return <div className="thread-review-route">
    <div><small>{translate("依頼元")}</small><bdi>{parent || translate("新しい会話")}</bdi></div>
    <ArrowRight aria-hidden/>
    <div><small>{translate("共有先")}</small><strong><bdi>{destination || translate("新しい会話")}</bdi></strong>
      <small><bdi>{modelLabel(model)}</bdi></small></div>
    <small>{recipient ? translate("回答の先頭 {0} 文字までを依頼元の {1} に自動で返します。",threadExcerpt,modelLabel(recipient)) :
      translate("結果は自動で戻りません。依頼先の会話で確認できます。")}</small>
  </div>;
}

export function ThreadDetails({review}:{review:ThreadReview}) {
  const modelLabel=useDestinationLabel();
  const format=new Intl.DateTimeFormat(language(),{dateStyle:"medium",timeStyle:"short"});
  if (review.action==="send" || review.action==="launch") return <div className="thread-review">
    {review.action==="launch" ? <strong><bdi>{review.title}</bdi></strong> : <Summary item={review.item} format={format}/>}
    <small>{translate("依頼先 · {0}",modelLabel(review.model))}</small>
    <div className="thread-review-message thread-review-prompt"><pre dir="auto">{review.prompt}</pre></div>
    {review.action==="launch" ? <small>{translate("新しい個人チャットに依頼文だけを送ります。結果は自動で戻りません。")}</small> : <>
      <small>{translate(review.steer ? "進行中の依頼に、この内容を今すぐ伝えます。" : "依頼先の現在の会話履歴を使います。会議資料・添付ファイルは渡しません。")}</small>
      <small>{review.recipient ? translate("結果の先頭 {0} 文字までを {1} に自動で返します。",threadExcerpt,modelLabel(review.recipient)) :
        translate("結果は自動で戻りません。依頼先の会話で確認できます。")}</small>
    </>}
    <small>{translate("依頼先がほかの会話を参照するときは毎回確認します。編集や再依頼はできません。")}</small>
  </div>;
  if (review.action==="interrupt") return <div className="thread-review">
    <Summary item={review.item} format={format}/>
    <small>{translate("次の依頼だけを中止します。手動の会話は続きます。")}</small>
    {review.runs.map(run=><div key={run.id} className="thread-review-message"><pre dir="auto">{run.prompt}</pre></div>)}
  </div>;
  if (review.action==="wait") return <div className="thread-review">
    <Summary item={review.item} format={format}/>
    <small>{helperLabel(review.run.status)} · <bdi>{review.run.prompt}</bdi></small>
    {threadRunActive(review.run) && <small>{translate("最長 {0} 秒待ちます。待機を終了しても依頼は続きます。",Math.ceil(review.timeout/1000))}</small>}
    {review.run.excerpt && <div className="thread-review-message"><pre dir="auto">{review.run.excerpt}</pre></div>}
    <small>{translate("実行状態と回答の先頭 {0} 文字までをこの会話に共有します。",threadExcerpt)}</small>
  </div>;
  if (review.action==="create") return <div className="thread-review">
    <strong><bdi>{review.title}</bdi></strong>
    <small>{translate("個人チャットの履歴に空の会話を作ります。発言や会議資料は引き継ぎません。")}</small>
  </div>;
  if (review.action==="rename") return <div className="thread-review">
    <Summary item={review.item} format={format}/>
    <div className="thread-review-change"><ArrowDown aria-hidden/><strong><bdi>{review.title}</bdi></strong></div>
  </div>;
  if (review.action==="read") return <div className="thread-review">
    {review.route && <ThreadRoute route={review.route}/>}
    <Summary item={review.item} format={format}/>
    <small>{translate(review.route ? "表示中の発言だけを依頼先のモデルに共有します。画像は含みません。" : "表示中の発言だけをこの会話のモデルに共有します。画像は含みません。")}</small>
    {!review.messages.length && <p>{translate("発言はありません。")}</p>}
    {review.messages.toReversed().map(message=>{
      const own=isOwnMessage(message);
      const label=own ? translate("自分の発言") : speaker(message);
      return <div className="thread-review-message" key={message.position} role="group" data-own={own || undefined}
        aria-label={label}>
        <small>{!own && `${label} · `}{format.format(message.created)}{message.offset ? ` · ${translate("前のページの続き")}` : ""}</small>
        <pre dir="auto">{message.body}</pre>
        {message.truncated && <small>{translate("この発言の続きは共有されません。")}</small>}
      </div>;
    })}
  </div>;
  return <div className="thread-review">
    {review.route && <ThreadRoute route={review.route}/>}
    <small>{translate("会話名・所属・更新日時・状態・ID を共有します。本文は含みません。")}</small>
    {review.query && <strong><bdi>「{review.query}」</bdi></strong>}
    {review.statuses && <small>{review.statuses.map(status=>translate(states[status])).join(" · ")}</small>}
    {!review.items.length && <p>{translate("該当する会話はありません。")}</p>}
    {review.items.map(item=><Summary key={item.id} item={item} format={format}/>)}
    {review.more && <small>{translate("次のページは別途確認が必要です。")}</small>}
  </div>;
}
