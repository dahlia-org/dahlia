import { createMemo, createSignal, onCleanup, Show, untrack } from "solid-js";
import { CalendarClock, FilePenLine, ListChecks, Maximize2, Minimize2, Settings2, ShieldCheck, Timer } from "@lucide/solid";
import type { ToolReview } from "../contract/tool-review";
import type { ScheduleDraft } from "../contract/tasks";
import type { Model, ModelChoice } from "../contract/provider";
import { ReviewDestination, useDestinationLabel } from "./chat/review-destination";
import { destinationLabel } from "./reasoning";
import { createTranslator } from "./language";
import { fallbackNotice, unresolvedReview } from "./chat/review-policy";
import { runsInHome } from "../contract/tasks";
import { scheduleLabel, sharingScope, usesClock } from "./agents/schedule-options";
import { language, translate } from "./language-core";
import { ProjectDetails } from "./chat/ProjectReview";
import { WorkerDetails } from "./agents/WorkerActivity";
import { DelegationDetails } from "./chat/DelegationReview";
import { ThreadDetails } from "./chat/ThreadReview";
import { FileDetails } from "./chat/FileReview";
import { ReminderDetails } from "./agents/Reminders";
import { InboxDetails } from "./agents/InboxReview";
import { SettingsReview } from "./chat/SettingsReview";
import { CalendarDetails, CalendarRoute } from "./chat/CalendarReview";
import { CalendarEditDetails } from "./chat/CalendarEditReview";
import { ExternalToolReview } from "./chat/ExternalToolReview";
import { presentation, type Confirmation } from "./chat/review-presentation";
import "./chat/tool-review.css";

const icons={CalendarClock, FilePenLine, ListChecks, Settings2, ShieldCheck};

function ScheduleSummary({item,automatic}:{item:ScheduleDraft;automatic?:ModelChoice}) {
  const label=useDestinationLabel();
  return <div class="review-schedule"><bdi>{scheduleLabel(item)}</bdi>
    {automatic && <small>{translate("モデル：{0}",automatic.model ? label(automatic) : translate("未選択"))}</small>}
    <pre>{item.prompt}</pre></div>;
}

function Details({request}:{request:Confirmation}) {
  switch (request.kind) {
    case "web": return <div class="external-review">
      <p>{translate(request.operation === "get_search_content" ? "この会話で取得した結果を AI に共有します。" :
        request.operation === "fetch_content" ? "指定した URL を外部から読み取り、内容を AI に共有します。" :
        "検索サービスに次の内容を送り、結果を AI に共有します。")}</p>
      <pre dir="ltr">{request.arguments}</pre>
    </div>;
    case "project": return <ProjectDetails review={request}/>;
    case "file": return <FileDetails request={request}/>;
    case "calendar": return <Show when={language()} keyed>{locale=><CalendarDetails review={request} locale={locale}/>}</Show>;
    case "calendarEdit": return <Show when={language()} keyed>{locale=><CalendarEditDetails review={request} locale={locale}/>}</Show>;
    case "settings": return <SettingsReview {...request}/>;
    case "workers": return <WorkerDetails review={request}/>;
    case "inbox": return <InboxDetails review={request}/>;
    case "delegation": return <DelegationDetails review={request}/>;
    case "threads": return <Show when={language()} keyed>{locale=><ThreadDetails review={request} locale={locale}/>}</Show>;
    case "reminders": return <ReminderDetails review={request} paused={request.paused}/>;
    case "mcpPage":
    case "external": return <ExternalToolReview request={request}/>;
    case "schedules": return request.schedules.length ? request.schedules.map(item=><div>
      {!item.enabled && <small>{translate("停止中")}</small>}<ScheduleSummary item={item}/></div>) : <>{translate("オートメーションはありません")}</>;
    case "schedule": {
      const {action,previous,draft} = request;
      const replaces = previous && (previous.trigger !== draft.trigger || previous.cron!==draft.cron || previous.minutes !== draft.minutes || previous.prompt !== draft.prompt);
      return <>
        {action === "update" && previous && <details><summary>{translate("変更前")}</summary><ScheduleSummary item={previous}/></details>}
        <ScheduleSummary item={draft} automatic={request.automatic}/>
        {usesClock(draft.trigger) && <small>{translate("Mac の現地時刻（{0}）に合わせます。移動しても同じ日には繰り返しません。", Intl.DateTimeFormat().resolvedOptions().timeZone)}</small>}
        {action === "delete" || action === "update" && replaces ? <small>{translate("変更を保存すると、このオートメーションで待機中のタスクは中止されます。")}</small> : null}
        {action === "pause" ? <small>{translate("一時停止すると、待機中のタスクも再開まで保留されます。")}</small> : action !== "delete" && <>
          {runsInHome(draft.trigger) && <small>{translate("Bot のホームチャットで実行します。新着の確認には Slack または Gmail を選んでください。")}</small>}
          {sharingScope(draft.trigger,draft.calendar) && <p class="review-disclosure">{sharingScope(draft.trigger,draft.calendar)}</p>}
          {action === "update" && !previous?.enabled && <small>{translate("このオートメーションは一時停止のままです。")}</small>}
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
        {request.kind === "soul" && <p class="review-disclosure">{translate("次の会話と自動実行から、この役割を使います。")}</p>}
      </>;
    }
  }
}

type Props={
  request:ToolReview;catalog?:Model[];noticeModel?:ModelChoice;disabled:boolean;
  decide:(allow:boolean)=>Promise<boolean>;stop?:()=>void;
};

function Countdown(props:{deadline:number}) {
  const t=createTranslator();
  const [now,setNow]=createSignal(Date.now());
  const timer=setInterval(()=>setNow(Date.now()),1000);
  onCleanup(()=>clearInterval(timer));
  return <span role="timer">{t("残り {0} 秒",Math.max(0,Math.ceil((props.deadline-now())/1000)))}</span>;
}

function ReviewPanel(props:Props) {
  // The caller keys this component by review id. Keep the reviewed payload fixed.
  const request=untrack(()=>props.request);
  const [submitted,submit]=createSignal(false);
  let deciding=false;
  const unresolved=()=>unresolvedReview(request,props.catalog,props.noticeModel);
  const disabled=()=>submitted() || props.disabled || props.request?.id!==request.id;
  async function choose(allow:boolean) {
    if (deciding || disabled() || allow && unresolved()) return;
    deciding=true;
    submit(true);
    if (!await props.decide(allow)) {deciding=false;submit(false);}
  }
  const stop=()=>props.stop && <button type="button" disabled={disabled()} onClick={()=>props.stop?.()}>{translate("生成を中止する")}</button>;
  if (request.kind==="workerWait") return <section class="worker-wait" aria-label={translate("タスクの結果を待っています")}>
    <Timer aria-hidden="true"/>
    <div><strong role="status">{translate("タスクの結果を待っています")}</strong><bdi>{request.item.title}</bdi></div>
    <Countdown deadline={request.deadline}/>
    <button class="quiet" disabled={disabled()} onClick={()=>choose(false)} aria-description={translate("タスクはそのまま続きます。")}>{translate("待機だけ終了")}</button>
    {stop()}
  </section>;

  const view=createMemo(()=>presentation(request));
  const Icon=icons[untrack(view).Icon];
  const name=()=>request.kind==="external" ? translate("外部ツールの実行確認") : view().label;
  const [expanded,expand]=createSignal(false);
  let dialog!:HTMLDialogElement,panel!:HTMLElement,resize!:HTMLButtonElement,content!:HTMLDivElement;
  function toggle() {
    const top=content.scrollTop;
    if (dialog.open) {
      dialog.close();
      dialog.before(panel);
    } else {
      dialog.append(panel);
      dialog.showModal();
    }
    expand(dialog.open);
    content.scrollTop=top;
    resize.focus({preventScroll:true});
  }
  onCleanup(()=>{if (dialog?.open) dialog.close();});
  const modelLabel=useDestinationLabel();
  return <>
    <section ref={panel} class="tool-review" aria-label={name()}>
      <div class="review-heading" role="status"><Icon aria-hidden="true"/><strong>{view().label}</strong>{"agent" in request && <bdi>{request.agent}</bdi>}
        <button type="button" ref={resize} class="quiet review-size" aria-label={expanded() ? translate("元の大きさに戻す") : translate("確認内容を広げる")}
          onClick={toggle}>{expanded() ? <Minimize2/> : <Maximize2/>}</button>
      </div>
      {request.kind==="calendar" && <CalendarRoute {...request}/>}
      <Show when={props.noticeModel}>{choice=><small class="review-notice">{translate("イベント通知 · {0} · 操作ごとに確認",modelLabel(choice()))}</small>}</Show>
      <div class="review-content" ref={content} tabindex={0}>
        {request.fallback && <p class="review-fallback">{translate(fallbackNotice[request.fallback])}</p>}
        <Details request={request}/>
      </div>
      <div class="actions">
        <Show when={props.request?.remainingReviews}>{count=><small role="status">{translate("ほかに確認待ち {0} 件",count())}</small>}</Show>
        {stop()}
        <button disabled={disabled()} onClick={()=>choose(false)}>{translate(request.kind==="mcpPage" ? "キャンセル" : "拒否")}</button>
        <button class={view().destructive ? "danger" : "primary"} disabled={disabled() || unresolved()} onClick={()=>choose(true)}>{view().accept}</button>
      </div>
    </section>
    <dialog ref={dialog} aria-label={name()} class="review-expanded" onCancel={event=>{event.preventDefault();toggle();}}/>
  </>;
}

export function ToolConfirmation(props:Props) {
  return <ReviewDestination value={choice=>destinationLabel(choice,props.catalog)}>
    <ReviewPanel {...props}/>
  </ReviewDestination>;
}
